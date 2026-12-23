import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import test from "node:test";
import { DatabaseSync } from "node:sqlite";
import { fileURLToPath } from "node:url";

import worker, { computeCostMicros, executeDueCloudSchedules } from "../src/index.js";
import { computeRealtimeVoiceCostMicros } from "../src/admin-ops-works.js";
import {
  getPublicCallableModels,
  resolveCatalogModelForExecution,
  refreshOfficialPricesFromAIHubMix,
} from "../src/model-catalog.js";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const schemaSql = fs.readFileSync(path.join(__dirname, "..", "schema.sql"), "utf8");

function makeD1(sqlite) {
  function stmt(sql, bound = []) {
    return {
      bind(...args) { return stmt(sql, args); },
      async first() { return sqlite.prepare(sql).get(...bound) ?? null; },
      async all() { return { results: sqlite.prepare(sql).all(...bound) }; },
      async run() {
        const res = sqlite.prepare(sql).run(...bound);
        return { success: true, meta: { changes: res.changes, last_row_id: Number(res.lastInsertRowid) } };
      },
      _sql: sql,
      _bound: bound,
    };
  }
  return {
    prepare(sql) { return stmt(sql); },
    async batch(stmts) {
      sqlite.exec("BEGIN");
      try {
        const out = [];
        for (const s of stmts) out.push(await s.run());
        sqlite.exec("COMMIT");
        return out;
      } catch (err) {
        sqlite.exec("ROLLBACK");
        throw err;
      }
    },
  };
}

function makeEnv(sqlite, overrides = {}) {
  return {
    DB: makeD1(sqlite),
    ADMIN_SECRET: "audit-admin-secret",
    AIHUBMIX_API_KEY: "sk-audit-test",
    AUTO_CREDIT_PAUSED: "false",
    OPEN_ALL_MODELS: "true",
    USD_TO_CNY_RATE: "7.25",
    ...overrides,
  };
}

test("Audit P0: no fake verified, failed probes stay blocked, and fallback-priced rows are rejected", async () => {
  const sqlite = new DatabaseSync(":memory:");
  sqlite.exec(schemaSql);
  const env = makeEnv(sqlite);

  // Seed: 1) unprobed row marked verified in DB without last_probed_at, 2) failed probe, 3) fallback-priced row, 4) genuinely probed row
  sqlite.prepare(
    `INSERT INTO model_catalog (model_id, upstream_provider, vendor, display_name, capabilities_json, pricing_mode, input_price_per_million, output_price_per_million, official_input_usd_per_million, official_output_usd_per_million, pricing_status, official_reference_note, enabled, probe_status, last_probed_at, deprecated)
     VALUES
     ('gpt-4o', 'aihubmix', 'OpenAI', 'GPT-4o', '["chat"]', 'token', 27.1875, 108.75, 2.5, 10, 'priced', '官方 $2.5 / $10', 1, 'verified', NULL, 0),
     ('bad-perm-model', 'aihubmix', 'OpenAI', 'Bad Perm', '["chat"]', 'token', 10, 20, 1, 2, 'priced', '官方 $1 / $2', 0, 'permission_denied', '2026-12-23 00:00:00', 0),
     ('unknown-fallback-model', 'aihubmix', 'Other', 'Unknown', '["chat"]', 'token', 15, 45, NULL, NULL, 'priced', '默认统一 Token 单价（可在后台调整）', 1, 'verified', NULL, 0),
     ('gpt-4o-mini', 'aihubmix', 'OpenAI', 'GPT-4o Mini', '["chat"]', 'token', 1.6313, 6.525, 0.15, 0.6, 'priced', '官方 $0.15 / $0.6', 1, 'verified', '2026-12-23 00:00:00', 0)`
  ).run();

  const pubModels = await getPublicCallableModels(env, [], () => new Set());
  const byId = Object.fromEntries(pubModels.map((m) => [m.id, m]));

  assert.equal(byId["gpt-4o"].probeStatus, "unverified", "verified without last_probed_at MUST downgrade to unverified");
  assert.equal(byId["gpt-4o-mini"].probeStatus, "verified", "verified WITH last_probed_at stays verified");
  assert.equal(byId["bad-perm-model"], undefined, "failed probe MUST NOT reappear under OPEN_ALL_MODELS");
  assert.equal(byId["unknown-fallback-model"], undefined, "fallback-priced model MUST NOT appear in public callable models");

  const execFailed = await resolveCatalogModelForExecution(env, { pricing: [] }, "bad-perm-model", "chat", () => new Set());
  assert.equal(execFailed.code, "model_probe_failed");
  assert.equal(execFailed.status, 403);

  const execFallback = await resolveCatalogModelForExecution(env, { pricing: [] }, "unknown-fallback-model", "chat", () => new Set());
  assert.equal(execFallback.code, "model_unpriced");
  assert.equal(execFallback.status, 403);
});

test("Audit P0/P1: AIHubMix /api/v1/models prices Claude 5.6 & Kimi K3.2, enables Claude 5.6 thinking, blocks Kimi vision", async () => {
  const sqlite = new DatabaseSync(":memory:");
  sqlite.exec(schemaSql);
  const env = makeEnv(sqlite);
  const originalFetch = globalThis.fetch;

  globalThis.fetch = async (url) => {
    const u = String(url);
    if (u.includes("/api/v1/models")) {
      return new Response(JSON.stringify({
        data: [
          { model_id: "claude-sonnet-5-6", pricing: { input: 2.2, output: 11, cache_read: 0.11 }, input_modalities: "text,image,pdf", reasoning: true },
          { model_id: "claude-opus-5-6", pricing: { input: 4.4, output: 22, cache_read: 0.22 }, input_modalities: "text,image,pdf", reasoning: true },
          { model_id: "coding-kimi-k3.2-flash", pricing: { input: 0.15, output: 0.6, cache_read: 0.003 }, input_modalities: "text", reasoning: null },
        ],
      }), { status: 200, headers: { "Content-Type": "application/json" } });
    }
    if (u.includes("/v1/models")) {
      return new Response(JSON.stringify({
        data: [
          { id: "claude-sonnet-5-6" },
          { id: "claude-opus-5-6" },
          { id: "coding-kimi-k3.2-flash" },
        ],
      }), { status: 200, headers: { "Content-Type": "application/json" } });
    }
    if (u.includes("/v1/chat/completions")) {
      return new Response(JSON.stringify({
        model: "claude-sonnet-5-6",
        choices: [{ message: { content: "OK" } }],
        usage: { prompt_tokens: 10, completion_tokens: 5 },
      }), { status: 200, headers: { "Content-Type": "application/json" } });
    }
    return new Response("unexpected: " + u, { status: 500 });
  };

  try {
    const disc = await worker.fetch(new Request("https://gw.test/v1/admin/models/discover", {
      method: "POST",
      headers: { "Content-Type": "application/json", "X-WuMind-Admin-Secret": "audit-admin-secret" },
      body: JSON.stringify({ providers: ["aihubmix"], autoOpen: true }),
    }), env);
    assert.equal(disc.status, 200);
    const body = await disc.json();
    const byId = Object.fromEntries(body.models.map((m) => [m.id, m]));

    assert.equal(byId["claude-sonnet-5-6"].inputPricePerMillion, 23.925);
    assert.equal(byId["claude-sonnet-5-6"].outputPricePerMillion, 119.625);
    assert.equal(byId["claude-sonnet-5-6"].supportsThinking, true);
    assert.equal(byId["claude-sonnet-5-6"].probeStatus, "unverified");

    assert.equal(byId["claude-opus-5-6"].inputPricePerMillion, 47.85);
    assert.equal(byId["claude-opus-5-6"].outputPricePerMillion, 239.25);
    assert.equal(byId["claude-opus-5-6"].supportsThinking, true);

    assert.ok(Math.abs(byId["coding-kimi-k3.2-flash"].inputPricePerMillion - 1.63125) < 0.001);
    assert.equal(byId["coding-kimi-k3.2-flash"].outputPricePerMillion, 6.525);
    assert.equal(byId["coding-kimi-k3.2-flash"].supportedParams.supportsVision, false);

    // Register user with balance and verify Kimi blocks images while Claude 5.6 allows deepThinking
    const reg = await (await worker.fetch(new Request("https://gw.test/v1/account/register", {
      method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ displayName: "AuditUser" }),
    }), env)).json();
    sqlite.prepare("UPDATE users SET balance_micros = 10000000 WHERE id = ?").run(reg.userID);

    const kimiVision = await worker.fetch(new Request("https://gw.test/v1/chat/completions", {
      method: "POST",
      headers: { "Content-Type": "application/json", Authorization: `Bearer ${reg.userToken}` },
      body: JSON.stringify({
        model: "coding-kimi-k3.2-flash",
        messages: [{ role: "user", content: "看图", images: [{ mimeType: "image/png", base64Data: "iVBORw0KGgo=" }] }],
      }),
    }), env);
    assert.equal(kimiVision.status, 400);
    assert.equal((await kimiVision.json()).code, "vision_not_supported");

    const pending = [];
    const ctx = { waitUntil(p) { pending.push(p); } };
    const claudeThink = await worker.fetch(new Request("https://gw.test/v1/chat/completions", {
      method: "POST",
      headers: { "Content-Type": "application/json", Authorization: `Bearer ${reg.userToken}` },
      body: JSON.stringify({
        model: "claude-sonnet-5-6",
        deepThinking: true,
        messages: [{ role: "user", content: "推理一下" }],
      }),
    }), env, ctx);
    assert.equal(claudeThink.status, 200, `claudeThink failed: ${claudeThink.status}`);
    await claudeThink.text();
    await Promise.allSettled(pending);

    // Also test refreshOfficialPricesFromAIHubMix updates stale fallback row in-place without changing probe_status
    sqlite.prepare("UPDATE model_catalog SET input_price_per_million = 15, output_price_per_million = 45, official_reference_note = '默认统一 Token 单价' WHERE model_id = 'claude-opus-5-6'").run();
    const refRes = await refreshOfficialPricesFromAIHubMix(env);
    assert.equal(refRes.ok, true);
    const opusAfter = sqlite.prepare("SELECT input_price_per_million, output_price_per_million, probe_status FROM model_catalog WHERE model_id = 'claude-opus-5-6'").get();
    assert.equal(opusAfter.input_price_per_million, 47.85);
    assert.equal(opusAfter.output_price_per_million, 239.25);
    assert.equal(opusAfter.probe_status, "unverified");
  } finally {
    globalThis.fetch = originalFetch;
  }
});

test("Audit P0: chat probe rejects HTTP 200 empty response & realtime probe passes on HTTP 101 WS", async () => {
  const sqlite = new DatabaseSync(":memory:");
  sqlite.exec(schemaSql);
  const env = makeEnv(sqlite);
  const originalFetch = globalThis.fetch;

  sqlite.prepare(
    `INSERT INTO model_catalog (model_id, upstream_provider, vendor, display_name, capabilities_json, pricing_mode, input_price_per_million, output_price_per_million, official_input_usd_per_million, official_output_usd_per_million, pricing_status, enabled, probe_status, deprecated)
     VALUES
     ('empty-200-chat', 'aihubmix', 'OpenAI', 'Empty Chat', '["chat"]', 'token', 1, 2, 0.1, 0.2, 'priced', 0, 'unverified', 0),
     ('gpt-realtime-2.1', 'aihubmix', 'OpenAI', 'RT 2.1', '["realtime_voice"]', 'per_minute', 0, 0, NULL, NULL, 'priced', 1, 'unverified', 0)`
  ).run();

  let wsClosed = false;
  globalThis.fetch = async (url) => {
    const u = String(url);
    if (u.includes("/chat/completions")) {
      return new Response(JSON.stringify({ choices: [{ message: { content: "" } }] }), { status: 200 });
    }
    if (u.includes("/v1/realtime")) {
      return {
        status: 101,
        ok: false,
        webSocket: { accept() {}, close() { wsClosed = true; } },
        async text() { return ""; },
      };
    }
    return new Response("err", { status: 500 });
  };

  try {
    const probeRes = await worker.fetch(new Request("https://gw.test/v1/admin/models/probe", {
      method: "POST",
      headers: { "Content-Type": "application/json", "X-WuMind-Admin-Secret": "audit-admin-secret" },
      body: JSON.stringify({ modelIDs: ["empty-200-chat", "gpt-realtime-2.1"] }),
    }), env);
    assert.equal(probeRes.status, 200);
    const data = await probeRes.json();
    const byId = Object.fromEntries(data.results.map((r) => [r.id, r]));

    assert.equal(byId["empty-200-chat"].probeStatus, "error", "empty HTTP 200 must fail probe");
    assert.equal(byId["gpt-realtime-2.1"].probeStatus, "verified", "WS 101 handshake must pass realtime probe");
    assert.equal(wsClosed, true, "probe WS must be closed cleanly");
  } finally {
    globalThis.fetch = originalFetch;
  }
});

test("Audit P1: computeCostMicros avoids double-counting OpenAI reasoning tokens and honors cache price", () => {
  const item = { inputPricePerMillion: 10, outputPricePerMillion: 20, cachePricePerMillion: 2 };
  // OpenAI/AIHubMix: completion_tokens=500 already includes reasoning_tokens=300; prompt=1000 includes cached=600
  const openaiMicros = computeCostMicros(item, 1000, 500, 300, {
    reasoningIncludedInCompletion: true,
    cachedPromptTokens: 600,
  });
  // Expected: 400*10 + 600*2 + 500*20 = 4000 + 1200 + 10000 = 15200
  assert.equal(openaiMicros, 15200);

  // Gemini: candidatesTokenCount=200 is separate from thoughtsTokenCount=300
  const geminiMicros = computeCostMicros(item, 1000, 200, 300, {
    reasoningIncludedInCompletion: false,
    cachedPromptTokens: 600,
  });
  // Expected: 400*10 + 600*2 + 500*20 = 15200
  assert.equal(geminiMicros, 15200);
});

test("Audit P0: realtime voice split-token 1.5x billing & atomic insufficient-balance ledger", async () => {
  // 1M text in ($4) + 1M audio in ($32) + 1M cached text/audio ($0.40) + 1M audio out ($64) = $100.40
  const mixed = computeRealtimeVoiceCostMicros({
    input_tokens: 3_000_000,
    output_tokens: 1_000_000,
    input_token_details: {
      text_tokens: 1_000_000,
      audio_tokens: 2_000_000,
      cached_tokens: 1_000_000,
      cached_tokens_details: { audio_tokens: 1_000_000 },
    },
    output_token_details: {
      text_tokens: 0,
      audio_tokens: 1_000_000,
    },
  }, "gpt-realtime-2.1", { USD_TO_CNY_RATE: "7.25" });
  const expectedUSD = 4 + 32 + 0.4 + 64;
  assert.ok(Math.abs(mixed.totalUSD - expectedUSD) < 1e-6);
  assert.equal(mixed.retailMicros, Math.ceil(expectedUSD * 7.25 * 1.5 * 1_000_000));

  // Verify pure text vs pure audio differentiate cleanly
  const pureText = computeRealtimeVoiceCostMicros({
    input_tokens: 1_000_000,
    output_tokens: 1_000_000,
    input_token_details: { text_tokens: 1_000_000, audio_tokens: 0 },
    output_token_details: { text_tokens: 1_000_000, audio_tokens: 0 },
  }, "gpt-realtime-2.1", { USD_TO_CNY_RATE: "7.25" });
  assert.equal(pureText.retailMicros, Math.ceil(28 * 7.25 * 1.5 * 1_000_000));

  // Verify atomic insufficient-balance settlement logic (same SQL as handleRealtimeVoice)
  const sqlite = new DatabaseSync(":memory:");
  sqlite.exec(schemaSql);
  const db = makeD1(sqlite);
  sqlite.prepare("INSERT INTO users (id, token_hash, balance_micros) VALUES ('WM-RT001', 'h1', 10000)").run();
  const costMicros = 50000;
  await db.batch([
    db.prepare(
      `INSERT INTO ledger
       (user_id, kind, provider, model, prompt_tokens, completion_tokens, cost_micros, upstream_cost_micros, balance_before_micros, balance_after_micros, environment, note)
       SELECT id, 'realtime_voice', 'aihubmix', 'gpt-realtime-2.1', 100, 100, MIN(balance_micros, ?), ?, balance_micros, MAX(0, balance_micros - ?), 'production', 'test'
       FROM users WHERE id = ?`
    ).bind(costMicros, 33333, costMicros, "WM-RT001"),
    db.prepare(
      `UPDATE users
       SET total_spent_micros = total_spent_micros + MIN(balance_micros, ?),
           upstream_spent_micros = upstream_spent_micros + ?,
           balance_micros = MAX(0, balance_micros - ?),
           updated_at = datetime('now')
       WHERE id = ?`
    ).bind(costMicros, 33333, costMicros, "WM-RT001"),
  ]);
  const userAfter = sqlite.prepare("SELECT balance_micros, total_spent_micros FROM users WHERE id = 'WM-RT001'").get();
  const ledgerRow = sqlite.prepare("SELECT cost_micros, balance_before_micros, balance_after_micros FROM ledger WHERE user_id = 'WM-RT001'").get();
  assert.equal(userAfter.balance_micros, 0);
  assert.equal(userAfter.total_spent_micros, 10000);
  assert.equal(ledgerRow.cost_micros, 10000, "ledger cost_micros MUST equal exact deducted amount, NOT full bill");
  assert.equal(ledgerRow.balance_before_micros, 10000);
  assert.equal(ledgerRow.balance_after_micros, 0);
});

test("Audit P1: scheduled tasks enforce unified admin exempt (DB + env allowlist) and daily cap", async () => {
  const sqlite = new DatabaseSync(":memory:");
  sqlite.exec(schemaSql);
  const env = makeEnv(sqlite, {
    ADMIN_EXEMPT_USER_IDS: "WM-ENVADM",
    ADMIN_EXEMPT_DAILY_CAP_YUAN: "100",
  });
  const now = Math.floor(Date.now() / 1000);

  sqlite.prepare(
    `INSERT INTO model_catalog (model_id, upstream_provider, vendor, display_name, capabilities_json, pricing_mode, input_price_per_million, output_price_per_million, official_input_usd_per_million, official_output_usd_per_million, pricing_status, enabled, probe_status, last_probed_at, deprecated)
     VALUES ('gpt-4o-mini', 'aihubmix', 'OpenAI', 'GPT-4o Mini', '["chat"]', 'token', 1.6313, 6.525, 0.15, 0.6, 'priced', 1, 'verified', '2026-12-23 00:00:00', 0)`
  ).run();

  // 3 users: normal (charged), DB exempt (not charged + ledger), env-only exempt (not charged + ledger)
  sqlite.prepare("INSERT INTO users (id, token_hash, balance_micros, billing_exempt) VALUES ('WM-NORM', 'hn', 5000000, 0)").run();
  sqlite.prepare("INSERT INTO users (id, token_hash, balance_micros, billing_exempt) VALUES ('WM-DBADM', 'hd', 0, 1)").run();
  sqlite.prepare("INSERT INTO users (id, token_hash, balance_micros, billing_exempt) VALUES ('WM-ENVADM', 'he', 5000000, 0)").run();

  for (const [sid, uid] of [["SCH-N", "WM-NORM"], ["SCH-D", "WM-DBADM"], ["SCH-E", "WM-ENVADM"]]) {
    sqlite.prepare(
      `INSERT INTO schedules (id, user_id, title, prompt, model_id, recurrence_kind, timezone, schedule_hour, schedule_minute, execution_mode, status, enabled, next_run_epoch)
       VALUES (?, ?, '早报', '总结一下', 'gpt-4o-mini', 'once', 'Asia/Shanghai', 8, 0, 'ai_run', 'active', 1, ?)`
    ).run(sid, uid, now - 60);
  }

  const originalFetch = globalThis.fetch;
  globalThis.fetch = async () => new Response(JSON.stringify({
    choices: [{ message: { content: "今日简报完成" } }],
    usage: { prompt_tokens: 1000, completion_tokens: 500 },
  }), { status: 200, headers: { "Content-Type": "application/json" } });

  try {
    await executeDueCloudSchedules(env);

    const normUser = sqlite.prepare("SELECT balance_micros FROM users WHERE id = 'WM-NORM'").get();
    const dbAdmUser = sqlite.prepare("SELECT balance_micros FROM users WHERE id = 'WM-DBADM'").get();
    const envAdmUser = sqlite.prepare("SELECT balance_micros FROM users WHERE id = 'WM-ENVADM'").get();

    assert.ok(normUser.balance_micros < 5000000, "normal user MUST be charged");
    assert.equal(dbAdmUser.balance_micros, 0, "DB exempt user balance MUST stay 0");
    assert.equal(envAdmUser.balance_micros, 5000000, "env allowlist exempt user MUST NOT be charged");

    const dbAdmLedger = sqlite.prepare("SELECT kind, cost_micros, upstream_cost_micros FROM ledger WHERE user_id = 'WM-DBADM'").get();
    const envAdmLedger = sqlite.prepare("SELECT kind, cost_micros, upstream_cost_micros FROM ledger WHERE user_id = 'WM-ENVADM'").get();

    assert.equal(dbAdmLedger.kind, "admin_exempt_schedule_chat");
    assert.equal(dbAdmLedger.cost_micros, 0);
    assert.ok(dbAdmLedger.upstream_cost_micros > 0);
    assert.equal(envAdmLedger.kind, "admin_exempt_schedule_chat");
    assert.equal(envAdmLedger.cost_micros, 0);
    assert.equal(envAdmLedger.upstream_cost_micros > 0, true);
  } finally {
    globalThis.fetch = originalFetch;
  }
});

test("Closed upstream video endpoint returns upstream_endpoint_closed and releases credit reservation", async () => {
  const sqlite = new DatabaseSync(":memory:");
  sqlite.exec(schemaSql);
  const env = makeEnv(sqlite, {
    OPEN_ALL_MODELS: "true",
    USD_TO_CNY_RATE: "7.25",
  });
  const token = "wm-test-token-closed-ep";
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(token));
  const tokenHash = Array.from(new Uint8Array(digest)).map((b) => b.toString(16).padStart(2, "0")).join("");
  sqlite.prepare("INSERT INTO users (id, token_hash, balance_micros, reserved_micros) VALUES ('WM-VID01', ?, 10000000, 0)").run(tokenHash);
  sqlite.prepare(
    `INSERT INTO model_catalog (
       model_id, upstream_provider, vendor, display_name, capabilities_json,
       pricing_mode, unit_price_yuan, official_unit_usd, pricing_status,
       supported_params_json, enabled, probe_status, deprecated
     ) VALUES (
       'doubao-seedance-1-0-pro-fast-251015', 'aihubmix', 'ByteDance', '即梦 Seedance 1.0 极速省钱', '["video"]',
       'per_second', 0.0674, 0.0062, 'priced',
       '{"seconds":["4","5","6"],"sizes":["480x854","854x480"],"supportedResolutions":["480p","720p"],"protocol":"aihubmix_seedance"}',
       1, 'unverified', 0
     )`
  ).run();

  const originalFetch = globalThis.fetch;
  globalThis.fetch = async () => new Response(JSON.stringify({
    error: { message: "The request targeted an endpoint that is currently closed or temporarily unavailable." },
  }), { status: 400, headers: { "Content-Type": "application/json" } });

  try {
    const req = new Request("https://wumind-billing-gateway.wuyong9494.workers.dev/v1/videos", {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        Authorization: `Bearer ${token}`,
      },
      body: JSON.stringify({
        model: "doubao-seedance-1-0-pro-fast-251015",
        prompt: "暴雨夜监控中心镜头缓慢推进",
        seconds: "5",
        resolution: "480p",
        aspectRatio: "9:16",
      }),
    });
    const res = await worker.fetch(req, env, { waitUntil() {} });
    const data = await res.json();
    assert.equal(res.ok, false);
    assert.equal(data.code, "upstream_endpoint_closed");
    assert.match(data.error, /上游节点当前已关闭或维护中/);
    assert.match(data.error, /本次未扣费/);
    const userAfter = sqlite.prepare("SELECT balance_micros, reserved_micros FROM users WHERE id = 'WM-VID01'").get();
    assert.equal(userAfter.balance_micros, 10000000, "balance must be untouched");
    assert.equal(userAfter.reserved_micros, 0, "credit reservation must be released");
  } finally {
    globalThis.fetch = originalFetch;
  }
});

test("Invalid video duration (e.g. kling-video-o1 rejecting 15s) auto-clamps to 10s and returns seconds='10'", async () => {
  const sqlite = new DatabaseSync(":memory:");
  sqlite.exec(schemaSql);
  const env = makeEnv(sqlite, {
    OPEN_ALL_MODELS: "true",
    USD_TO_CNY_RATE: "7.25",
  });
  const token = "wm-test-token-kling-dur";
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(token));
  const tokenHash = Array.from(new Uint8Array(digest)).map((b) => b.toString(16).padStart(2, "0")).join("");
  sqlite.prepare("INSERT INTO users (id, token_hash, balance_micros, reserved_micros) VALUES ('WM-VID02', ?, 50000000, 0)").run(tokenHash);
  sqlite.prepare(
    `INSERT INTO model_catalog (
       model_id, upstream_provider, vendor, display_name, capabilities_json,
       pricing_mode, unit_price_yuan, official_unit_usd, pricing_status,
       supported_params_json, enabled, probe_status, deprecated
     ) VALUES (
       'kling-video-o1', 'aihubmix', 'Kling', '可灵 Video O1', '["video"]',
       'per_second', 0.9189, 0.0845, 'priced',
       '{"seconds":["5","10","15"],"sizes":["480x854","854x480"],"supportedResolutions":["480p","720p"],"protocol":"aihubmix_kling"}',
       1, 'unverified', 0
     )`
  ).run();

  const seenDurations = [];
  const originalFetch = globalThis.fetch;
  globalThis.fetch = async (_url, init) => {
    const body = JSON.parse(init?.body || "{}");
    seenDurations.push(body.duration);
    if (body.duration === 15) {
      return new Response(JSON.stringify({
        error: { message: "The model provider rejected the request. Details: 1201: duration value '15' is invalid" },
      }), { status: 400, headers: { "Content-Type": "application/json" } });
    }
    return new Response(JSON.stringify({
      id: "task_kling_clamped_10",
      status: "queued",
    }), { status: 200, headers: { "Content-Type": "application/json" } });
  };

  try {
    const req = new Request("https://wumind-billing-gateway.wuyong9494.workers.dev/v1/videos", {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        Authorization: `Bearer ${token}`,
      },
      body: JSON.stringify({
        model: "kling-video-o1",
        prompt: "雨夜天台对峙",
        seconds: "15",
        resolution: "480p",
        aspectRatio: "9:16",
      }),
    });
    const res = await worker.fetch(req, env, { waitUntil() {} });
    const data = await res.json();
    assert.equal(res.ok, true);
    assert.deepEqual(seenDurations, [15, 10]);
    assert.equal(String(data.seconds), "10");
  } finally {
    globalThis.fetch = originalFetch;
  }
});
