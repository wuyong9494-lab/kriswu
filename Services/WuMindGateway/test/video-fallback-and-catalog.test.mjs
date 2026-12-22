import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import { DatabaseSync } from "node:sqlite";
import { fileURLToPath } from "node:url";
import test from "node:test";
import worker from "../src/index.js";
import { buildAIHubMixWan26VideoRequest } from "../src/model-catalog.js";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const schemaSql = fs.readFileSync(path.join(__dirname, "../schema.sql"), "utf8");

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

test("AIHubMix video fallback, Kling sound/input_reference, and Runway vs Imagen classification", async () => {
  const sqlite = new DatabaseSync(":memory:");
  sqlite.exec(schemaSql);
  const DB = makeDB(sqlite);
  const calls = [];
  const originalFetch = globalThis.fetch;

  let seedanceStripAttempts = 0;

  globalThis.fetch = async (input, init = {}) => {
    const url = typeof input === "string" ? input : input.url;
    const method = (init.method || "GET").toUpperCase();
    const bodyText = init.body ? String(init.body) : "";
    calls.push({ url, method, body: bodyText });

    if (url === "https://aihubmix.com/v1/models" && method === "GET") {
      return Response.json({
        data: [
          { id: "runway-gen4-turbo" },
          { id: "imagen-3.0-generate-002" },
          { id: "sora-2" },
          { id: "veo-3" },
          { id: "doubao-seedance-2-0-fast-260128" },
          { id: "kling-v3-omni" },
        ],
      });
    }

    if (url === "https://aihubmix.com/v1/videos" && method === "POST") {
      const parsed = JSON.parse(bodyText);
      if (parsed.model === "sora-2") {
        // Simulate legacy route 404 -> must fall back to /ai/v1/videos
        return Response.json({ error: { message: "route not found" } }, { status: 404 });
      }
      if (parsed.model === "doubao-seedance-2-0-fast-260128") {
        if (parsed.prompt === "seedance strip retry") {
          seedanceStripAttempts += 1;
          if ("generate_audio" in (parsed.extra_body || {})) {
            return Response.json({ error: { message: "unknown field generate_audio" } }, { status: 422 });
          }
          return Response.json({ id: "seed_stripped_ok", status: "in_progress" });
        }
        assert.equal(parsed.extra_body?.generate_audio, true);
        // Seedance fallback destination succeeds
        return Response.json({ id: "seed_fallback_1", status: "in_progress" });
      }
      if (parsed.model === "kling-v3-omni") {
        assert.equal(parsed.sound, "on");
        assert.equal(parsed.image, "data:image/jpeg;base64,/9j/4AAQSkZJRg==");
        return Response.json({ id: "kling_snd_1", status: "completed" });
      }
      return Response.json({ error: "unexpected v1/videos" }, { status: 400 });
    }

    if (url === "https://aihubmix.com/ai/v1/videos" && method === "POST") {
      const parsed = JSON.parse(bodyText);
      if (parsed.model === "sora-2") {
        // Fallback destination succeeds
        return Response.json({ id: "sora_fallback_1", status: "in_progress" });
      }
      if (parsed.model === "doubao-seedance-2-0-fast-260128") {
        assert.equal(parsed.generate_audio, true);
        // Simulate /ai/v1/videos 422 -> must fall back to /v1/videos
        return Response.json({ error: { message: "unsupported schema" } }, { status: 422 });
      }
      return Response.json({ error: "unexpected ai/v1/videos" }, { status: 400 });
    }

    return Response.json({ error: `unexpected ${method} ${url}` }, { status: 404 });
  };

  const env = {
    DB,
    ADMIN_SECRET: "adm_secret_2026",
    AIHUBMIX_API_KEY: "sk-test",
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
    const reg = await call("POST", "/v1/account/register", { displayName: "Fallback测试" });
    const authHdr = { Authorization: `Bearer ${reg.data.userToken}` };
    await call("POST", "/v1/admin/topup", {
      userID: reg.data.userID,
      amountYuan: 50,
      environment: "production",
      idempotencyKey: "fb-fund",
    }, adminHdr);

    const disc = await call("POST", "/v1/admin/models/discover", { providers: ["aihubmix"] }, adminHdr);
    assert.equal(disc.status, 200);
    const runway = disc.data.models.find((m) => m.id === "runway-gen4-turbo");
    const imagen = disc.data.models.find((m) => m.id === "imagen-3.0-generate-002");
    const sora = disc.data.models.find((m) => m.id === "sora-2");
    const veo3 = disc.data.models.find((m) => m.id === "veo-3");
    const kling = disc.data.models.find((m) => m.id === "kling-v3-omni");
    const seedance = disc.data.models.find((m) => m.id === "doubao-seedance-2-0-fast-260128");
    assert.ok(runway && runway.capabilities.includes("video"), "runway-gen4-turbo must be classified as video");
    assert.equal(runway.supportedParams.supportsInputReference, true);
    assert.equal(runway.supportedParams.supportsNativeAudio, false);
    assert.equal(sora.supportedParams.supportsNativeAudio, true);
    assert.equal(veo3.supportedParams.supportsNativeAudio, true);
    assert.equal(kling.supportedParams.supportsNativeAudio, true);
    assert.equal(seedance.supportedParams.supportsNativeAudio, true);
    assert.ok(imagen && !imagen.capabilities.includes("video"), "imagen-3.0-generate-002 must NOT be classified as video");
    assert.ok(imagen.capabilities.includes("text_to_image"));

    // Wan 2.6 helper sets audio: true
    const wanReq = buildAIHubMixWan26VideoRequest(
      { provider: "aihubmix", baseOrigin: "https://aihubmix.com" },
      "wan2.6-t2v",
      "rainy night alley",
      5,
      "720x1280",
      null,
      true
    );
    assert.equal(wanReq.payload.audio, true);
    assert.equal(wanReq.url, "https://aihubmix.com/ai/v1/videos");

    // Mark models verified and enabled directly in DB for deterministic submit tests
    await DB.prepare(`
      UPDATE model_catalog
      SET enabled = 1, probe_status = 'verified', pricing_status = 'verified', unit_price_yuan = 0.5, pricing_mode = 'per_second'
      WHERE model_id IN ('sora-2', 'doubao-seedance-2-0-fast-260128', 'kling-v3-omni')
    `).run();

    // 1. Sora 2 falls back from /v1/videos (404) -> /ai/v1/videos (200)
    const soraRes = await call("POST", "/v1/videos", {
      model: "sora-2",
      prompt: "fallback test sora",
      seconds: "4",
      size: "720x1280",
    }, { ...authHdr, "Idempotency-Key": "sora-fb-1" });
    assert.equal(soraRes.status, 200);
    assert.equal(soraRes.data.endpoint, "https://aihubmix.com/ai/v1/videos");

    // 2. Seedance falls back from /ai/v1/videos (422) -> /v1/videos (200) and forwards generate_audio: true
    const seedRes = await call("POST", "/v1/videos", {
      model: "doubao-seedance-2-0-fast-260128",
      prompt: "fallback test seedance",
      seconds: "5",
      size: "720x1280",
      sound: "on",
    }, { ...authHdr, "Idempotency-Key": "seed-fb-1" });
    assert.equal(seedRes.status, 200);
    assert.equal(seedRes.data.endpoint, "https://aihubmix.com/v1/videos");

    // 3. Seedance strips unknown generate_audio field and retries once on 422
    const seedStripRes = await call("POST", "/v1/videos", {
      model: "doubao-seedance-2-0-fast-260128",
      prompt: "seedance strip retry",
      seconds: "5",
      size: "720x1280",
      sound: "on",
    }, { ...authHdr, "Idempotency-Key": "seed-strip-1" });
    assert.equal(seedStripRes.status, 200);
    assert.equal(seedanceStripAttempts, 2);

    // 4. Kling forwards sound: "on" and image (from input_reference)
    const klingRes = await call("POST", "/v1/videos", {
      model: "kling-v3-omni",
      prompt: "kling sound & ref",
      seconds: "5",
      size: "720x1280",
      sound: "on",
      input_reference: "data:image/jpeg;base64,/9j/4AAQSkZJRg==",
    }, { ...authHdr, "Idempotency-Key": "kling-snd-1" });
    assert.equal(klingRes.status, 200);
  } finally {
    globalThis.fetch = originalFetch;
  }
});
