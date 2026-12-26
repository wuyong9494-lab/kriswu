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


async function mediaFixture(t, exempt = false) {
  const sqlite = new DatabaseSync(":memory:");
  t.after(() => sqlite.close());
  sqlite.exec(schemaSql);
  const env = makeEnv(sqlite, { WELCOME_BALANCE_YUAN: "0" });
  const request = (path, key, token, body) => worker.fetch(new Request("https://gw.test" + path, {
    method: body ? "POST" : "GET",
    headers: { Authorization: "Bearer " + token, "Idempotency-Key": key, "Content-Type": "application/json" },
    body: JSON.stringify(body),
  }), env);
  const register = async () => (await request("/v1/account/register", "", "", { displayName: "媒体测试" })).json();
  const { userID, userToken } = await register();
  sqlite.prepare("UPDATE users SET balance_micros = 50000000, billing_exempt = ? WHERE id = ?").run(Number(exempt), userID);
  const post = (path, key, body) => request(path, key, userToken, body);
  const recover = (key, token = userToken) => request("/v1/videos/recovery", key, token);
  const account = () => request("/v1/account/me", "", userToken);
  return { sqlite, env, userID, post, recover, register, account };
}

for (const exempt of [false, true]) {
  test(`video receipt lookup is owner-only, read-only and handles works synced before/during POST (exempt=${exempt})`, async t => {
    const { sqlite, userID, register, post, recover } = await mediaFixture(t, exempt);
    const other = await register();
    const syncWork = () => sqlite.prepare(
      "INSERT INTO user_works (id, user_id, work_type, idempotency_key) VALUES ('WRK-client', ?, 'video', 'vid-original')"
    ).run(userID);
    if (!exempt) syncWork();
    const upstream = t.mock.method(globalThis, "fetch", async () => {
      if (exempt) syncWork();
      return Response.json({ id: "provider-id", status: "queued" });
    });
    assert.equal((await recover("vid-original", "bad-token")).status, 401);
    assert.equal((await recover("vid-original/")).status, 400);
    assert.equal((await recover("")).status, 400);
    assert.equal((await (await recover("vid-original")).json()).job, null);
    const body = { model: "sora-2", prompt: "日出", seconds: "4", size: "1280x720" };
    const created = await (await post("/v1/videos", "vid-original", body)).json();
    assert.equal(created.workID, "WRK-client", JSON.stringify(created));
    assert.equal(sqlite.prepare("SELECT work_id FROM video_jobs WHERE id = ?").get(created.id).work_id, created.workID);
    assert.equal((await (await post("/v1/videos", "vid-original", body)).json()).id, created.id);
    const changes = () => sqlite.prepare("SELECT total_changes() AS n").get().n;
    const before = changes();
    const receipt = await (await recover("vid-original")).json();
    assert.equal(receipt.idempotencyKey, "vid-original");
    assert.equal(receipt.job.id, created.id);
    assert.equal(receipt.job.workID, created.workID);
    assert.equal(receipt.job.seconds, "4");
    assert.equal(receipt.job.adminExempt, exempt);
    assert.equal((await (await recover("vid-original", other.userToken)).json()).job, null);
    assert.equal((await (await recover("vid-other")).json()).job, null);
    assert.equal(changes(), before, "recovery cannot poll or settle");
    if (exempt) {
      sqlite.exec("DELETE FROM credit_reservations");
      assert.equal((await (await recover("vid-original")).json()).job.id, created.id, "legacy exempt work");
    } else {
      sqlite.exec("DELETE FROM user_works");
      assert.equal((await (await recover("vid-original")).json()).job.id, created.id, "reservation fallback");
    }
    assert.equal(upstream.mock.callCount(), 1);
  });

  test(`Kling extension and lip-sync retain original job and reservation (exempt=${exempt})`, async t => {
    const { sqlite, userID, post, recover, env } = await mediaFixture(t, exempt);
    env.KLING_API_KEY = "test-provider";
    sqlite.prepare(
      `INSERT INTO video_jobs (id, user_id, upstream_job_id, upstream_route, model_id, reservation_id, seconds)
       VALUES ('VID-source', ?, 'provider-source', 'kling_official', 'kling-v3-omni', 'source-res', 8)`
    ).run(userID);
    const upstream = t.mock.method(globalThis, "fetch", async () => Response.json({ data: { task_id: "provider-job" } }));
    for (const action of ["extend", "lip-sync"]) {
      const submit = () => post("/v1/videos/" + action, action, { sourceJobID: "VID-source", text: "你好", seconds: 5 });
      const first = await (await submit()).json();
      assert.ok(first.id?.startsWith("VID-"), JSON.stringify(first));
      assert.equal(first.seconds, action === "extend" ? "5" : "8");
      if (exempt) assert.equal(first.reservedYuan, 0);
      else if (action === "lip-sync") assert.equal(first.reservedYuan, 5.2);
      else assert.ok(first.reservedYuan > 0);
      const { job } = await (await recover(action)).json();
      assert.equal(job.id, first.id);
      assert.equal(job.reservedYuan, first.reservedYuan);
      assert.equal(job.model, first.model);
      assert.equal((await (await submit()).json()).id, first.id);
    }
    assert.equal(upstream.mock.callCount(), 2);
  });

  for (const speech of [true, false]) {
    test(`managed ${speech ? "TTS" : "ASR"} deduplicates concurrent and settled calls (exempt=${exempt})`, async t => {
      const { sqlite, userID, post, env, account } = await mediaFixture(t, exempt);
      const started = Promise.withResolvers();
      const release = Promise.withResolvers();
      const upstream = t.mock.method(globalThis, "fetch", async () => {
        started.resolve();
        await release.promise;
        return speech ? new Response("ID3-audio") : Response.json({ text: "字幕" });
      });
      const run = () => speech ? post("/v1/audio/speech", "same", { input: "朗读", format: "wav" })
        : post("/v1/audio/transcriptions", "same", { audioBase64: "AQID" });
      const pending = run();
      await started.promise;
      const duplicate = await run();
      release.resolve();
      assert.equal(duplicate.status, 409);
      assert.equal((await duplicate.json()).code, "idempotency_in_progress");
      const first = await pending;
      const cost = exempt ? 0 : speech ? 0.02 : 0.06;
      const wallet = sqlite.prepare("SELECT * FROM users WHERE id = ?").get(userID);
      assert.equal(wallet.reserved_micros, 0);
      assert.equal(wallet.balance_micros, (50 - cost) * 1e6);
      assert.equal(wallet.total_spent_micros, cost * 1e6);
      const summary = await (await account()).json();
      assert.equal(summary.todaySpentYuan, cost);
      assert.equal(summary.totalRequests, 1);
      assert.equal(wallet.upstream_spent_micros, exempt ? (speech ? 20000 : 60000) : 0);
      sqlite.prepare("UPDATE users SET balance_micros = 770000 WHERE id = ?").run(userID);
      env.ADMIN_EXEMPT_RPM = "1";
      const replay = await run();
      for (const response of [first, replay]) {
        const repeated = response === replay;
        assert.equal(response.status, 200);
        if (speech) {
          assert.equal(await response.text(), "ID3-audio");
          assert.equal(response.headers.get("Content-Type"), "audio/wav");
          assert.equal(response.headers.get("X-WuMind-Cost-Yuan"), String(repeated ? 0 : cost));
          assert.equal(response.headers.get("X-WuMind-Balance-Yuan"), String(repeated ? 0.77 : 50 - cost));
          assert.equal(response.headers.get("X-WuMind-Idempotent-Replay"), String(repeated));
          assert.equal(response.headers.get("X-WuMind-Admin-Exempt"), String(exempt));
        } else {
          const { text, billing, idempotentReplay } = await response.json();
          assert.equal(text, "字幕");
          assert.equal(Boolean(idempotentReplay), repeated);
          assert.equal(billing.costYuan, repeated ? 0 : cost);
          assert.equal(billing.balanceYuan, repeated ? 0.77 : 50 - cost);
          assert.equal(billing.adminExempt, exempt);
          for (const field of ["promptTokens", "completionTokens", "reasoningTokens"]) assert.ok(Number.isInteger(billing[field]));
        }
      }
      const collision = await post("/v1/audio/speech", "same", { input: "不同内容" });
      assert.equal((await collision.json()).code, "idempotency_conflict");
      sqlite.exec("UPDATE credit_reservations SET response_json = NULL");
      const missing = await run();
      assert.equal(missing.status, 409);
      assert.equal((await missing.json()).code, "duplicate_settled");
      assert.equal(upstream.mock.callCount(), 1);
      assert.equal(sqlite.prepare("SELECT COUNT(*) AS n FROM ledger WHERE kind LIKE '%audio_%'").get().n, 1);
    });
  }
}

test("TTS reports only the amount actually debited and never regenerates oversized results", async t => {
  const { sqlite, post } = await mediaFixture(t);
  const upstream = t.mock.method(globalThis, "fetch", async () => {
    sqlite.exec("UPDATE users SET balance_micros = 7000");
    return new Response(new Uint8Array(900_000));
  });
  const run = () => post("/v1/audio/speech", "long", { input: "朗读" });
  const first = await run();
  assert.equal(first.headers.get("X-WuMind-Cost-Yuan"), "0.007");
  assert.equal(first.headers.get("X-WuMind-Balance-Yuan"), "0");
  assert.equal((await (await run()).json()).code, "duplicate_settled");
  assert.equal(upstream.mock.callCount(), 1);
});
