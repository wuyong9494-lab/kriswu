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
    assert.equal(m.probeStatus, "verified", `${m.id} should be verified`);
    const positivePrice = m.pricingMode === "token"
      ? (Number(m.inputPricePerMillion) > 0 || Number(m.outputPricePerMillion) > 0)
      : Number(m.unitPriceYuan) > 0;
    assert.ok(positivePrice, `${m.id} must never be priced at ¥0`);
  }
});

test("admin discover with autoOpen prices and enables custom unpriced models in 1 step", async () => {
  const sqlite = new DatabaseSync(":memory:");
  sqlite.exec(schemaSql);
  const env = makeEnv(sqlite, { OPEN_ALL_MODELS: "false" });
  const originalFetch = globalThis.fetch;

  globalThis.fetch = async (url) => {
    const u = String(url);
    if (u.includes("/models")) {
      return new Response(JSON.stringify({
        data: [
          { id: "gpt-4o-mini" },
          { id: "custom-brand-new-llm-2026" },
          { id: "custom-new-image-gen" },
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

    const customChat = data.models.find((m) => m.id === "custom-brand-new-llm-2026");
    assert.ok(customChat, "custom chat model discovered");
    assert.equal(customChat.enabled, true);
    assert.equal(customChat.probeStatus, "verified");
    assert.equal(customChat.pricingStatus, "priced");
    assert.ok(customChat.inputPricePerMillion > 0 && customChat.outputPricePerMillion > 0);
  } finally {
    globalThis.fetch = originalFetch;
  }
});

test("resolveCatalogModelForExecution allows uncatalogued passthrough models with non-zero fallback pricing when OPEN_ALL_MODELS=true", async () => {
  const sqlite = new DatabaseSync(":memory:");
  sqlite.exec(schemaSql);
  const env = makeEnv(sqlite);
  const parseAllowlist = () => new Set();

  const chatRes = await resolveCatalogModelForExecution(env, { pricing: [] }, "some-brand-new-chat-v9", "chat", parseAllowlist);
  assert.ok(!chatRes.error, `expected success, got ${chatRes.error}`);
  assert.equal(chatRes.model.upstreamProvider, "aihubmix");
  assert.ok(chatRes.model.inputPricePerMillion > 0 && chatRes.model.outputPricePerMillion > 0);

  const imgRes = await resolveCatalogModelForExecution(env, { pricing: [] }, "gpt-image-2", "image_edit", parseAllowlist);
  assert.ok(!imgRes.error, `expected success, got ${imgRes.error}`);
  assert.ok(imgRes.model.unitPriceYuan > 0);

  const vidRes = await resolveCatalogModelForExecution(env, { pricing: [] }, "veo-3.1-fast-generate-preview", "video", parseAllowlist);
  assert.ok(!vidRes.error, `expected success, got ${vidRes.error}`);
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
