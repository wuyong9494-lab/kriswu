import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import test from "node:test";
import { DatabaseSync } from "node:sqlite";

import worker from "../src/index.js";
import {
  buildAIHubMixNativeVideoPayload,
  classifyVideoCostTier,
  resolveVideoPerSecondPricing,
  resolveVideoResolutionPricingMaps,
} from "../src/model-catalog.js";

const SCHEMA_SQL = fs.readFileSync(
  path.resolve(import.meta.dirname, "../schema.sql"),
  "utf8"
);

function makeDB(sqlite) {
  const mkStmt = (sql, bound = []) => ({
    bind: (...args) => mkStmt(sql, args),
    first: async () => sqlite.prepare(sql).get(...bound) ?? null,
    all: async () => ({ results: sqlite.prepare(sql).all(...bound) }),
    run: async () => {
      const info = sqlite.prepare(sql).run(...bound);
      return { success: true, meta: { changes: info.changes, last_row_id: info.lastInsertRowid } };
    },
  });
  return {
    prepare: (sql) => mkStmt(sql),
    batch: async (stmts) => {
      const out = [];
      sqlite.exec("BEGIN");
      try {
        for (const s of stmts) out.push(await s.run());
        sqlite.exec("COMMIT");
      } catch (err) {
        sqlite.exec("ROLLBACK");
        throw err;
      }
      return out;
    },
    exec: async (sql) => {
      sqlite.exec(sql);
      return { count: 1 };
    },
  };
}

test("resolution-tiered video pricing maps prevent below-cost 720p/1080p billing", () => {
  const seedanceFast = resolveVideoResolutionPricingMaps("doubao-seedance-1-0-pro-fast-251015");
  assert.ok(seedanceFast);
  assert.equal(seedanceFast.costTier, "economy");
  assert.equal(seedanceFast.resolutionPricesUSD["480p"], 0.0062);
  assert.equal(seedanceFast.resolutionPricesUSD["720p"], 0.0123);
  assert.equal(seedanceFast.resolutionPricesUSD["1080p"], 0.0298);
  assert.equal(seedanceFast.resolutionPricesYuan["480p"], 0.0674);
  assert.equal(seedanceFast.resolutionPricesYuan["720p"], 0.1338);
  assert.equal(seedanceFast.resolutionPricesYuan["1080p"], 0.3241);

  const seedance25 = resolveVideoResolutionPricingMaps("doubao-seedance-2-5-260628");
  assert.ok(seedance25);
  assert.equal(seedance25.costTier, "flagship");
  assert.equal(seedance25.resolutionPricesUSD["1080p"], 0.569);
  assert.equal(seedance25.resolutionPricesYuan["1080p"], 6.1879);

  const klingV3 = resolveVideoResolutionPricingMaps("kling-v3-omni");
  assert.ok(klingV3);
  assert.equal(klingV3.costTier, "balanced");
  assert.equal(klingV3.resolutionPricesYuan["720p"], 0.9189);
  assert.equal(klingV3.resolutionPricesYuan["1080p"], 1.2256);

  assert.equal(classifyVideoCostTier(0.0062), "economy");
  assert.equal(classifyVideoCostTier(0.0411), "economy");
  assert.equal(classifyVideoCostTier(0.0845), "balanced");
  assert.equal(classifyVideoCostTier(0.103), "flagship");
});

test("GET /v1/public/models enriches video models with costTier and tiered price maps", async () => {
  const sqlite = new DatabaseSync(":memory:");
  sqlite.exec(SCHEMA_SQL);
  const DB = makeDB(sqlite);

  sqlite.prepare(
    `INSERT OR REPLACE INTO model_catalog
     (model_id, upstream_provider, vendor, display_name, capabilities_json, pricing_mode, unit_price_yuan, official_unit_usd, fx_usd_to_cny, markup_multiplier, supported_params_json, enabled, probe_status, deprecated, pricing_status)
     VALUES ('doubao-seedance-1-5-pro-251215', 'aihubmix', 'ByteDance', '即梦 Seedance 1.5 Pro（原生音省钱）', '["video"]', 'per_second', 0.2447, 0.0225, 7.25, 1.5, '{"seconds":["4","5","8","10"],"sizes":["480x854","720x1280","1080x1920"],"protocol":"aihubmix_videos"}', 1, 'verified', 0, 'priced')`
  ).run();

  const env = {
    DB,
    ENVIRONMENT: "test",
    ADMIN_SECRET: "tier_admin_secret",
    AIHUBMIX_API_KEY: "test_aihubmix_key",
    AIHUBMIX_BASE_URL: "https://mock-aihubmix.local",
    APP_TOKEN_SECRET: "tier_token_secret",
  };
  const req = new Request("https://gw.local/v1/public/models?capability=video", { method: "GET" });
  const res = await worker.fetch(req, env, { waitUntil() {} });
  assert.equal(res.status, 200);
  const data = await res.json();
  const model = data.models.find((m) => m.id === "doubao-seedance-1-5-pro-251215");
  assert.ok(model, "Expected doubao-seedance-1-5-pro-251215 in public video models");
  assert.equal(model.supportedParams.costTier, "economy");
  assert.equal(model.supportedParams.resolutionPricesUSD["480p"], 0.0225);
  assert.equal(model.supportedParams.resolutionPricesUSD["720p"], 0.0487);
  assert.equal(model.supportedParams.resolutionPricesUSD["1080p"], 0.11);
  assert.equal(model.supportedParams.resolutionPricesYuan["480p"], 0.2447);
  assert.equal(model.supportedParams.resolutionPricesYuan["720p"], 0.5296);
  assert.equal(model.supportedParams.resolutionPricesYuan["1080p"], 1.1963);

  const p480 = resolveVideoPerSecondPricing(model, "480p");
  const p1080 = resolveVideoPerSecondPricing(model, "1080p");
  assert.equal(p480.perSecondYuan, 0.2447);
  assert.equal(p1080.perSecondYuan, 1.1963);
});

test("Seedance 1.0 Fast native payload omits generate_audio, caps refs at 2, allows 1080p", () => {
  const payload = buildAIHubMixNativeVideoPayload("doubao-seedance-1-0-pro-fast-251015", {
    prompt: "清晨街道咖啡馆外景",
    seconds: 5,
    resolution: "1080p",
    aspectRatio: "9:16",
    soundEnabled: true,
    referenceImages: [
      "data:image/png;base64,AAA=",
      "data:image/png;base64,BBB=",
      "data:image/png;base64,CCC=",
    ],
  });
  assert.equal(payload.model, "doubao-seedance-1-0-pro-fast-251015");
  assert.equal(payload.resolution, "1080p");
  assert.equal("generate_audio" in payload, false);
  const refs = payload.content?.filter((c) => c.type === "image_url") || [];
  assert.ok(refs.length <= 2, `Expected at most 2 reference images for Seedance 1.0, got ${refs.length}`);
});

test("POST /v1/videos reserves and returns exact resolution-tiered pricing", async () => {
  const sqlite = new DatabaseSync(":memory:");
  sqlite.exec(SCHEMA_SQL);
  const DB = makeDB(sqlite);

  const origFetch = globalThis.fetch;
  globalThis.fetch = async (input) => {
    const url = typeof input === "string" ? input : input.url;
    if (url.includes("/ai/v1/videos")) {
      return new Response(JSON.stringify({ id: "up_vid_tier_1", status: "queued", progress: 5 }), {
        status: 200,
        headers: { "Content-Type": "application/json" },
      });
    }
    return new Response(JSON.stringify({ error: { message: "unexpected url " + url } }), { status: 500 });
  };

  try {
    const env = {
      DB,
      ENVIRONMENT: "test",
      ADMIN_SECRET: "tier_admin_secret",
      AIHUBMIX_API_KEY: "test_aihubmix_key",
      AIHUBMIX_BASE_URL: "https://mock-aihubmix.local",
      APP_TOKEN_SECRET: "tier_token_secret",
    };
    const call = async (method, reqPath, body = null, headers = {}) => {
      const req = new Request(`https://gw.local${reqPath}`, {
        method,
        headers: { "Content-Type": "application/json", ...headers },
        body: body ? JSON.stringify(body) : null,
      });
      const res = await worker.fetch(req, env, { waitUntil() {} });
      return { status: res.status, data: await res.json() };
    };

    const reg = await call("POST", "/v1/account/register", { displayName: "tier-test-user" });
    assert.equal(reg.status, 200);
    const auth = { Authorization: `Bearer ${reg.data.userToken}` };
    sqlite.prepare("UPDATE users SET balance_micros = 50000000 WHERE id = ?").run(reg.data.userID); // ¥50

    sqlite.prepare(
      `INSERT OR REPLACE INTO model_catalog
       (model_id, upstream_provider, vendor, display_name, capabilities_json, pricing_mode, unit_price_yuan, official_unit_usd, supported_params_json, enabled, probe_status, deprecated)
       VALUES ('doubao-seedance-1-0-pro-fast-251015', 'aihubmix', 'ByteDance', 'Seedance 1.0 Fast', '["video"]', 'per_second', 0.0674, 0.0062, '{"seconds":["4","5","8","10"],"sizes":["480x854","854x480","720x1280","1280x720","1080x1920","1920x1080"],"protocol":"aihubmix_videos"}', 1, 'verified', 0)`
    ).run();
    sqlite.prepare(
      `INSERT OR REPLACE INTO model_catalog
       (model_id, upstream_provider, vendor, display_name, capabilities_json, pricing_mode, unit_price_yuan, official_unit_usd, supported_params_json, enabled, probe_status, deprecated)
       VALUES ('doubao-seedance-2-5-260628', 'aihubmix', 'ByteDance', 'Seedance 2.5', '["video"]', 'per_second', 1.1201, 0.103, '{"seconds":["4","5","8","10"],"sizes":["480x854","720x1280","1080x1920"],"protocol":"aihubmix_videos"}', 1, 'verified', 0)`
    ).run();

    // Ultra-cheap 5s 480p Seedance 1.0 Fast: 5 * 0.0674 = ¥0.337 (<< ¥1!)
    const cheap = await call("POST", "/v1/videos", {
      model: "doubao-seedance-1-0-pro-fast-251015",
      prompt: "省钱试拍",
      seconds: "5",
      size: "480x854",
      resolution: "480p",
    }, { ...auth, "Idempotency-Key": "tier-cheap-480p" });
    assert.equal(cheap.status, 200);
    assert.equal(cheap.data.resolution, "480p");
    assert.equal(cheap.data.unitPriceYuan, 0.0674);
    assert.equal(cheap.data.officialUnitUSD, 0.0062);
    assert.equal(cheap.data.reservedYuan, 0.337);

    // Flagship 5s 1080p Seedance 2.5: 5 * 6.1879 = ¥30.9395 (never sold at 480p ¥5.60!)
    const flagship = await call("POST", "/v1/videos", {
      model: "doubao-seedance-2-5-260628",
      prompt: "电影旗舰",
      seconds: "5",
      size: "1080x1920",
      resolution: "1080p",
    }, { ...auth, "Idempotency-Key": "tier-flagship-1080p" });
    assert.equal(flagship.status, 200);
    assert.equal(flagship.data.resolution, "1080p");
    assert.equal(flagship.data.unitPriceYuan, 6.1879);
    assert.equal(flagship.data.officialUnitUSD, 0.569);
    assert.equal(flagship.data.reservedYuan, 30.9395);
  } finally {
    globalThis.fetch = origFetch;
  }
});
