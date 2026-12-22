import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import { DatabaseSync } from "node:sqlite";
import { fileURLToPath } from "node:url";
import test from "node:test";
import worker from "../src/index.js";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const schemaSql = fs.readFileSync(path.join(__dirname, "../schema.sql"), "utf8");

// Minimal valid 1x1 PNG base64
const TINY_PNG_B64 =
  "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==";

function makeDB(sqlite) {
  return {
    prepare(sql) {
      let args = [];
      const stmtObj = {
        bind(...values) {
          args = values;
          return stmtObj;
        },
        _execSync() {
          const stmt = sqlite.prepare(sql);
          const r = stmt.run(...args);
          return { success: true, meta: { changes: Number(r.changes || 0), last_row_id: Number(r.lastInsertRowid || 0) } };
        },
        async first() {
          const stmt = sqlite.prepare(sql);
          return stmt.get(...args) ?? null;
        },
        async all() {
          const stmt = sqlite.prepare(sql);
          return { results: stmt.all(...args) };
        },
        async run() {
          return stmtObj._execSync();
        },
      };
      return stmtObj;
    },
    async batch(stmts) {
      sqlite.exec("BEGIN IMMEDIATE");
      try {
        for (const s of stmts) s._execSync();
        sqlite.exec("COMMIT");
        return [];
      } catch (err) {
        sqlite.exec("ROLLBACK");
        throw err;
      }
    },
  };
}

test("Gemini :generateContent n>1 runs parallel requests, merges images, and bills strictly for actual returned count", async () => {
  const sqlite = new DatabaseSync(":memory:");
  sqlite.exec(schemaSql);
  const DB = makeDB(sqlite);
  const originalFetch = globalThis.fetch;
  let callIndex = 0;
  let failOnCall = -1;

  globalThis.fetch = async (input, init = {}) => {
    const url = typeof input === "string" ? input : input.url;
    const method = (init.method || "GET").toUpperCase();
    if (url.startsWith("https://generativelanguage.googleapis.com/v1beta/models") && method === "GET") {
      return Response.json({
        models: [{ name: "models/gemini-2.5-flash-image-preview", displayName: "Gemini Image" }],
      });
    }
    if (url.includes("gemini-2.5-flash-image-preview:generateContent") && method === "POST") {
      callIndex += 1;
      if (callIndex === failOnCall) {
        return Response.json({ error: { message: "transient upstream error" } }, { status: 500 });
      }
      return Response.json({
        candidates: [
          {
            content: {
              parts: [{ inline_data: { mime_type: "image/png", data: TINY_PNG_B64 } }],
            },
          },
        ],
      });
    }
    return Response.json({ error: `unexpected ${method} ${url}` }, { status: 404 });
  };

  const env = {
    DB,
    ADMIN_SECRET: "adm_secret_2026",
    GEMINI_API_KEY: "AIza-test",
    WELCOME_BONUS_YUAN: "0",
    AUTO_CREDIT_PAUSED: "true",
    ALLOW_APPLE_PRODUCTION_IAP: "false",
  };

  async function call(method, route, body = null, headers = {}) {
    const req = new Request(`https://gw.test${route}`, {
      method,
      headers: { ...(body ? { "Content-Type": "application/json" } : {}), ...headers },
      body: body ? JSON.stringify(body) : undefined,
    });
    const res = await worker.fetch(req, env);
    return { status: res.status, data: await res.json() };
  }

  try {
    const adminHdr = { "X-WuMind-Admin-Secret": "adm_secret_2026" };
    const reg = await call("POST", "/v1/account/register", { displayName: "Gemini批量生图" });
    const authHdr = { Authorization: `Bearer ${reg.data.userToken}` };
    await call("POST", "/v1/admin/topup", {
      userID: reg.data.userID,
      amountYuan: 10,
      environment: "production",
      idempotencyKey: "gem-fund-1",
    }, adminHdr);

    await call("POST", "/v1/admin/models/discover", { providers: ["gemini"] }, adminHdr);
    await DB.prepare(`
      UPDATE model_catalog
      SET enabled = 1, probe_status = 'verified', pricing_status = 'verified', unit_price_yuan = 1.0, pricing_mode = 'per_image'
      WHERE model_id = 'gemini-2.5-flash-image-preview'
    `).run();

    // 1. Full success n=3 -> 3 calls, 3 images, ¥3.00 deducted (balance ¥7.00)
    callIndex = 0;
    failOnCall = -1;
    const res3 = await call("POST", "/v1/images/generations", {
      model: "gemini-2.5-flash-image-preview",
      prompt: "三张极光雪山壁纸",
      n: 3,
      aspect_ratio: "9:16",
      quality: "medium",
    }, { ...authHdr, "Idempotency-Key": "gem-batch-3" });
    assert.equal(res3.status, 200);
    assert.equal(callIndex, 3);
    assert.equal(res3.data.data.length, 3);
    assert.equal(res3.data.billing.costYuan, 3.0);
    assert.equal(res3.data.billing.balanceYuan, 7.0);

    // 2. Partial success 2/3 -> 3 calls, 2 images, ¥2.00 deducted (balance ¥5.00)
    callIndex = 0;
    failOnCall = 2;
    const res2 = await call("POST", "/v1/images/generations", {
      model: "gemini-2.5-flash-image-preview",
      prompt: "海边灯塔",
      n: 3,
      aspect_ratio: "16:9",
      quality: "low",
    }, { ...authHdr, "Idempotency-Key": "gem-batch-partial" });
    assert.equal(res2.status, 200);
    assert.equal(callIndex, 3);
    assert.equal(res2.data.data.length, 2);
    assert.equal(res2.data.billing.costYuan, 2.0);
    assert.equal(res2.data.billing.balanceYuan, 5.0);
  } finally {
    globalThis.fetch = originalFetch;
  }
});
