import test from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { DatabaseSync } from "node:sqlite";
import worker from "../src/index.js";
import { resolveCatalogModelForExecution } from "../src/model-catalog.js";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const schemaSql = fs.readFileSync(path.join(__dirname, "..", "schema.sql"), "utf8");
const wranglerToml = fs.readFileSync(path.join(__dirname, "..", "wrangler.toml"), "utf8");

function makeD1(sqlite) {
  return {
    prepare(sql) {
      let args = [];
      const stmtObj = {
        bind(...v) { args = v; return stmtObj; },
        async first() { return sqlite.prepare(sql).get(...args) ?? null; },
        async all() { return { results: sqlite.prepare(sql).all(...args) }; },
        async run() {
          const info = sqlite.prepare(sql).run(...args);
          return { success: true, meta: { changes: info.changes, last_row_id: info.lastInsertRowid } };
        },
        _execSync() {
          const info = sqlite.prepare(sql).run(...args);
          return { success: true, meta: { changes: info.changes, last_row_id: info.lastInsertRowid } };
        },
      };
      return stmtObj;
    },
    async batch(statements) {
      sqlite.exec("BEGIN IMMEDIATE");
      try {
        const out = [];
        for (const s of statements) out.push(s._execSync());
        sqlite.exec("COMMIT");
        return out;
      } catch (err) {
        try { sqlite.exec("ROLLBACK"); } catch {}
        throw err;
      }
    },
  };
}

function makeEnv(sqlite, overrides = {}) {
  return {
    DB: makeD1(sqlite),
    ADMIN_SECRET: "admin-secret-open-test",
    AIHUBMIX_API_KEY: "sk-test-open-all",
    AUTO_CREDIT_PAUSED: "false",
    ALLOW_APPLE_PRODUCTION_IAP: "true",
    ALLOW_APPLE_SANDBOX_TEST: "true",
    OPEN_ALL_MODELS: "true",
    ...overrides,
  };
}

test("wrangler.toml enables open-all models and paid recharge switches", () => {
  assert.match(wranglerToml, /AUTO_CREDIT_PAUSED\s*=\s*"false"/);
  assert.match(wranglerToml, /ALLOW_APPLE_PRODUCTION_IAP\s*=\s*"true"/);
  assert.match(wranglerToml, /ALLOW_APPLE_SANDBOX_TEST\s*=\s*"true"/);
  assert.match(wranglerToml, /OPEN_ALL_MODELS\s*=\s*"true"/);
});

test("OPEN_ALL_MODELS exposes flagship chat/image/video models on empty D1 with non-zero pricing", async () => {
  const sqlite = new DatabaseSync(":memory:");
  sqlite.exec(schemaSql);
  const env = makeEnv(sqlite);

  const res = await worker.fetch(new Request("https://gw.test/v1/public/models"), env);
  assert.equal(res.status, 200);
  const data = await res.json();
  const models = data.models || [];
  assert.ok(models.length >= 15, `expected flagship catalog models, got ${models.length}`);

  const hasChat = models.some((m) => m.capabilities.includes("chat"));
  const hasImage = models.some((m) => m.capabilities.includes("text_to_image"));
  const hasVideo = models.some((m) => m.capabilities.includes("video"));
  assert.ok(hasChat, "expected chat models");
  assert.ok(hasImage, "expected image models");
  assert.ok(hasVideo, "expected video models");

  for (const m of models) {
    assert.equal(m.enabled, true, `${m.id} should be enabled`);
    assert.equal(m.probeStatus, "unverified", `${m.id} must honestly report unverified before a real live probe`);
    const positivePrice = m.pricingMode === "token"
      ? (Number(m.inputPricePerMillion) > 0 || Number(m.outputPricePerMillion) > 0)
      : Number(m.unitPriceYuan) > 0;
    assert.ok(positivePrice, `${m.id} must never be priced at ¥0`);
  }
});

test("admin discover with autoOpen prices models with official metadata and blocks unpriced models honestly", async () => {
  const sqlite = new DatabaseSync(":memory:");
  sqlite.exec(schemaSql);
  const env = makeEnv(sqlite, { OPEN_ALL_MODELS: "false" });
  const originalFetch = globalThis.fetch;

  globalThis.fetch = async (url) => {
    const u = String(url);
    if (u.includes("/api/v1/models")) {
      return new Response(JSON.stringify({
        data: [
          { model_id: "custom-priced-llm-2026", pricing: { input: 1.0, output: 4.0, cache_read: 0.1 }, input_modalities: "text", reasoning: true },
        ],
      }), { status: 200, headers: { "Content-Type": "application/json" } });
    }
    if (u.includes("/v1/models")) {
      return new Response(JSON.stringify({
        data: [
          { id: "gpt-4o-mini" },
          { id: "custom-priced-llm-2026" },
          { id: "custom-brand-new-llm-2026" },
        ],
      }), { status: 200, headers: { "Content-Type": "application/json" } });
    }
    return new Response("unexpected", { status: 500 });
  };

  try {
    const req = new Request("https://gw.test/v1/admin/models/discover", {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "X-WuMind-Admin-Secret": "admin-secret-open-test",
      },
      body: JSON.stringify({ providers: ["aihubmix"], autoOpen: true }),
    });
    const res = await worker.fetch(req, env);
    assert.equal(res.status, 200);
    const data = await res.json();
    assert.equal(data.ok, true);
    assert.equal(data.autoOpened, true);
    assert.ok(data.totalDiscovered >= 3);

    const pricedChat = data.models.find((m) => m.id === "custom-priced-llm-2026");
    assert.ok(pricedChat, "custom priced chat model discovered");
    assert.equal(pricedChat.enabled, true);
    assert.equal(pricedChat.probeStatus, "unverified", "discovery must never write fake verified");
    assert.equal(pricedChat.pricingStatus, "priced");
    assert.equal(pricedChat.supportsThinking, true);
    assert.equal(pricedChat.supportedParams.supportsVision, false);
    assert.ok(pricedChat.inputPricePerMillion > 0 && pricedChat.outputPricePerMillion > 0);

    const unpricedChat = data.models.find((m) => m.id === "custom-brand-new-llm-2026");
    assert.ok(unpricedChat, "unpriced model recorded in catalog");
    assert.equal(unpricedChat.enabled, false, "unpriced model must stay disabled");
    assert.equal(unpricedChat.pricingStatus, "pending_pricing");
    assert.equal(unpricedChat.probeStatus, "unverified");
  } finally {
    globalThis.fetch = originalFetch;
  }
});

test("resolveCatalogModelForExecution blocks unpriced passthrough models and allows verified-price models as unverified", async () => {
  const sqlite = new DatabaseSync(":memory:");
  sqlite.exec(schemaSql);
  const env = makeEnv(sqlite);
  const parseAllowlist = () => new Set();

  const unpricedRes = await resolveCatalogModelForExecution(env, { pricing: [] }, "some-brand-new-chat-v9", "chat", parseAllowlist);
  assert.equal(unpricedRes.code, "model_unpriced");
  assert.equal(unpricedRes.status, 403);

  const imgRes = await resolveCatalogModelForExecution(env, { pricing: [] }, "gpt-image-2", "image_edit", parseAllowlist);
  assert.ok(!imgRes.error, `expected success, got ${imgRes.error}`);
  assert.equal(imgRes.model.probeStatus, "unverified");
  assert.ok(imgRes.model.unitPriceYuan > 0);

  const vidRes = await resolveCatalogModelForExecution(env, { pricing: [] }, "veo-3.1-fast-generate-preview", "video", parseAllowlist);
  assert.ok(!vidRes.error, `expected success, got ${vidRes.error}`);
  assert.equal(vidRes.model.probeStatus, "unverified");
  assert.ok(vidRes.model.unitPriceYuan > 0);
});

test("image generation reuses pre-created work ID with matching idempotencyKey and settles reservation cleanly", async () => {
  const sqlite = new DatabaseSync(":memory:");
  sqlite.exec(schemaSql);
  const env = makeEnv(sqlite);
  const originalFetch = globalThis.fetch;

  const regRes = await worker.fetch(new Request("https://gw.test/v1/account/register", {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ displayName: "ImageTestUser" }),
  }), env);
  assert.equal(regRes.status, 200);
  const regData = await regRes.json();
  const userID = regData.userID;
  const userToken = regData.userToken;

  // Give user ¥10.00 balance
  sqlite.prepare("UPDATE users SET balance_micros = 10000000, reserved_micros = 0 WHERE id = ?").run(userID);

  const idemKey = "img-PRECREATED-001";
  const preWorkID = "WRK-PRECREATED-001";
  const workRes = await worker.fetch(new Request("https://gw.test/v1/works", {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      Authorization: `Bearer ${userToken}`,
    },
    body: JSON.stringify({
      id: preWorkID,
      workType: "image",
      title: "预建作品",
      prompt: "test prompt",
      modelID: "gemini-3.1-flash-image-preview",
      status: "in_progress",
      idempotencyKey: idemKey,
    }),
  }), env);
  assert.equal(workRes.status, 200);

  const tinyPngB64 = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==";
  globalThis.fetch = async (url) => {
    const u = String(url);
    if (u.includes("generateContent")) {
      return new Response(JSON.stringify({
        candidates: [{
          content: {
            parts: [{
              inlineData: { mimeType: "image/png", data: tinyPngB64 },
            }],
          },
        }],
      }), { status: 200, headers: { "Content-Type": "application/json" } });
    }
    return new Response("unexpected: " + u, { status: 500 });
  };

  try {
    const imgRes = await worker.fetch(new Request("https://gw.test/v1/images/generations", {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        Authorization: `Bearer ${userToken}`,
        "Idempotency-Key": idemKey,
      },
      body: JSON.stringify({
        model: "gemini-3.1-flash-image-preview",
        prompt: "黄金时刻窗边柔和逆光人像特写",
        n: 1,
        size: "1024x1024",
        quality: "high",
        outputFormat: "png",
        idempotencyKey: idemKey,
      }),
    }), env);
    assert.equal(imgRes.status, 200);
    const imgData = await imgRes.json();
    assert.equal(imgData.ok, true);
    assert.equal(imgData.workID, preWorkID);
    assert.equal(imgData.billingResult, "settled");

    const userRow = sqlite.prepare("SELECT balance_micros, reserved_micros FROM users WHERE id = ?").get(userID);
    assert.equal(Number(userRow.reserved_micros), 0);
    assert.ok(Number(userRow.balance_micros) < 10000000);
  } finally {
    globalThis.fetch = originalFetch;
  }
});

test("AIHubMix discover merges verified image, video, and realtime models even when /v1/models omits them", async () => {
  const sqlite = new DatabaseSync(":memory:");
  sqlite.exec(schemaSql);
  const env = makeEnv(sqlite);
  const originalFetch = globalThis.fetch;

  globalThis.fetch = async (url) => {
    const u = String(url);
    if (u.includes("/v1/models")) {
      return new Response(JSON.stringify({
        data: [{ id: "deepseek-chat", owned_by: "deepseek" }],
      }), { status: 200, headers: { "Content-Type": "application/json" } });
    }
    return new Response("unexpected: " + u, { status: 500 });
  };

  try {
    const res = await worker.fetch(new Request("https://gw.test/v1/admin/models/discover", {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "X-WuMind-Admin-Secret": env.ADMIN_SECRET,
      },
      body: JSON.stringify({ providers: ["aihubmix"], autoOpen: true }),
    }), env);
    assert.equal(res.status, 200);

    const gptImg = sqlite.prepare("SELECT enabled, deprecated, pricing_status, unit_price_yuan FROM model_catalog WHERE model_id = ?").get("gpt-image-2.6-sunburst");
    assert.equal(gptImg.enabled, 1);
    assert.equal(gptImg.deprecated, 0);
    assert.ok(gptImg.unit_price_yuan > 0);

    const grokImg = sqlite.prepare("SELECT enabled, deprecated FROM model_catalog WHERE model_id = ?").get("grok-imagine-image-2.0");
    assert.equal(grokImg.enabled, 1);
    assert.equal(grokImg.deprecated, 0);

    const vid = sqlite.prepare("SELECT enabled, deprecated FROM model_catalog WHERE model_id = ?").get("gemini-omni-1.2-flash");
    assert.equal(vid.enabled, 1);
    assert.equal(vid.deprecated, 0);

    const rt = sqlite.prepare("SELECT enabled, deprecated FROM model_catalog WHERE model_id = ?").get("gpt-realtime");
    assert.equal(rt.enabled, 1);
    assert.equal(rt.deprecated, 0);
  } finally {
    globalThis.fetch = originalFetch;
  }
});

test("managed /v1/audio/speech, /v1/audio/transcriptions, and paginated /v1/account/ledger work end-to-end", async () => {
  const sqlite = new DatabaseSync(":memory:");
  sqlite.exec(schemaSql);
  const env = makeEnv(sqlite);
  const originalFetch = globalThis.fetch;

  const regRes = await worker.fetch(new Request("https://gw.test/v1/account/register", {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ displayName: "AudioLedgerUser" }),
  }), env);
  const regData = await regRes.json();
  sqlite.prepare("UPDATE users SET balance_micros = 5000000, reserved_micros = 0 WHERE id = ?").run(regData.userID);

  globalThis.fetch = async (url) => {
    const u = String(url);
    if (u.includes("/v1/audio/speech")) {
      return new Response(new Uint8Array([0x49, 0x44, 0x33, 0x03]), {
        status: 200,
        headers: { "Content-Type": "audio/mpeg" },
      });
    }
    if (u.includes("/v1/audio/transcriptions")) {
      return new Response(JSON.stringify({ text: "你好世界" }), {
        status: 200,
        headers: { "Content-Type": "application/json" },
      });
    }
    return new Response("unexpected: " + u, { status: 500 });
  };

  try {
    const ttsRes = await worker.fetch(new Request("https://gw.test/v1/audio/speech", {
      method: "POST",
      headers: { "Content-Type": "application/json", Authorization: `Bearer ${regData.userToken}` },
      body: JSON.stringify({ input: "测试语音合成", voice: "alloy" }),
    }), env);
    assert.equal(ttsRes.status, 200);
    assert.equal(ttsRes.headers.get("Content-Type"), "audio/mpeg");

    const sttRes = await worker.fetch(new Request("https://gw.test/v1/audio/transcriptions", {
      method: "POST",
      headers: { "Content-Type": "application/json", Authorization: `Bearer ${regData.userToken}` },
      body: JSON.stringify({ audioBase64: "AAAA", filename: "test.m4a", mimeType: "audio/m4a" }),
    }), env);
    assert.equal(sttRes.status, 200);
    const sttData = await sttRes.json();
    assert.equal(sttData.text, "你好世界");

    const ledgerRes = await worker.fetch(new Request("https://gw.test/v1/account/ledger?limit=1&offset=0", {
      method: "GET",
      headers: { Authorization: `Bearer ${regData.userToken}` },
    }), env);
    assert.equal(ledgerRes.status, 200);
    const ledgerData = await ledgerRes.json();
    assert.equal(ledgerData.ok, true);
    assert.equal(ledgerData.entries.length, 1);
    assert.equal(ledgerData.hasMore, true);
    assert.ok(ledgerData.monthlySpendYuan > 0);
  } finally {
    globalThis.fetch = originalFetch;
  }
});

