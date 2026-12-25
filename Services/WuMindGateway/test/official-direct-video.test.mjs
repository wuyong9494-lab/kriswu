import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import test from "node:test";
import { DatabaseSync } from "node:sqlite";

import worker from "../src/index.js";
import {
  signKlingJWT,
  buildKlingAuthToken,
  getKlingOfficialConfig,
  buildOfficialChannelCapabilities,
  buildKlingOfficialVideoRequest,
  buildArkOfficialVideoRequest,
  parseKlingTaskStatus,
  parseArkTaskStatus,
  cameraControlFallbackPrompt,
  motionBrushFallbackPrompt,
} from "../src/official-video-providers.js";

const SCHEMA_SQL = fs.readFileSync(path.resolve(import.meta.dirname, "../schema.sql"), "utf8");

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

test("signKlingJWT produces valid HS256 3-part JWT with iss/exp/nbf claims", async () => {
  const token = await signKlingJWT("ak_test_123", "sk_test_456", 1700000000);
  const parts = token.split(".");
  assert.equal(parts.length, 3);
  const header = JSON.parse(Buffer.from(parts[0], "base64url").toString("utf8"));
  const payload = JSON.parse(Buffer.from(parts[1], "base64url").toString("utf8"));
  assert.equal(header.alg, "HS256");
  assert.equal(header.typ, "JWT");
  assert.equal(payload.iss, "ak_test_123");
  assert.equal(payload.nbf, 1699999995);
  assert.equal(payload.exp, 1700001800);
});

test("buildKlingOfficialVideoRequest and buildArkOfficialVideoRequest shape official payloads accurately", () => {
  const klingReq = buildKlingOfficialVideoRequest(
    { baseOrigin: "https://api.klingai.com" },
    "kling-v3-omni",
    {
      prompt: "雨夜镜头推进",
      seconds: 10,
      resolution: "1080p",
      firstFrame: "data:image/png;base64,AAAA",
      lastFrame: "data:image/png;base64,BBBB",
      wantAudio: true,
      cameraControl: { horizontal: 2, zoom: 5, pan: 0, tilt: 0, roll: 0, vertical: 0 },
      motionBrush: {
        strokes: [{ points: [{ x: 0.1, y: 0.2 }, { x: 0.8, y: 0.3 }] }],
      },
    }
  );
  assert.equal(klingReq.url, "https://api.klingai.com/v1/videos/image2video");
  assert.equal(klingReq.body.mode, "pro");
  assert.equal(klingReq.body.duration, "10");
  assert.equal(klingReq.body.image, "AAAA");
  assert.equal(klingReq.body.image_tail, "BBBB");
  assert.equal(klingReq.body.sound, "on");
  assert.deepEqual(klingReq.body.camera_control, {
    type: "simple",
    config: { horizontal: 2, vertical: 0, pan: 0, tilt: 0, roll: 0, zoom: 5 },
  });
  assert.equal(klingReq.body.dynamic_masks.length, 1);

  // Seedance 2.5 first+last frame lock must omit ratio to avoid HTTP 400
  const arkReq = buildArkOfficialVideoRequest(
    { baseOrigin: "https://ark.cn-beijing.volces.com" },
    "doubao-seedance-2-5-260628",
    {
      prompt: "人物转身",
      seconds: 8,
      resolution: "720p",
      aspectRatio: "9:16",
      firstFrame: "https://example.com/a.jpg",
      lastFrame: "https://example.com/b.jpg",
      returnLastFrame: true,
    }
  );
  assert.equal(arkReq.url, "https://ark.cn-beijing.volces.com/api/v3/contents/generations/tasks");
  assert.equal("ratio" in arkReq.body, false);
  assert.equal(arkReq.body.return_last_frame, true);
  assert.equal(arkReq.body.content.filter((c) => c.role === "first_frame").length, 1);
  assert.equal(arkReq.body.content.filter((c) => c.role === "last_frame").length, 1);

  assert.ok(cameraControlFallbackPrompt({ zoom: 4, horizontal: -2 }).includes("向前推进变焦"));
  const brushHint = motionBrushFallbackPrompt({ strokes: [{ points: [{ x: 0.1, y: 0.8 }, { x: 0.7, y: 0.2 }] }] });
  assert.ok(brushHint.includes("向右") && brushHint.includes("向上"));
  assert.equal(parseKlingTaskStatus({ data: { task_status: "succeed", task_result: { videos: [{ id: "kv1", url: "https://cdn/k.mp4" }] } } }).status, "completed");
  assert.equal(parseArkTaskStatus({ status: "succeeded", content: { video_url: "https://cdn/a.mp4", last_frame_url: "https://cdn/last.jpg" } }).lastFrameURL, "https://cdn/last.jpg");
});

test("Official direct routing, /v1/public/capabilities, video-extend, lip-sync & AIHubMix fallback", async () => {
  const sqlite = new DatabaseSync(":memory:");
  sqlite.exec(SCHEMA_SQL);
  const DB = makeDB(sqlite);

  sqlite.prepare(
    `INSERT OR REPLACE INTO model_catalog
     (model_id, upstream_provider, vendor, display_name, capabilities_json, pricing_mode, unit_price_yuan, official_unit_usd, supported_params_json, enabled, probe_status, deprecated, pricing_status)
     VALUES ('kling-v3-omni', 'aihubmix', 'Kling', '可灵 3.0 Omni', '["video"]', 'per_second', 0.9189, 0.0845, '{"seconds":["5","10","15"],"sizes":["480x854","720x1280","1080x1920"],"protocol":"aihubmix_kling"}', 1, 'verified', 0, 'priced')`
  ).run();
  sqlite.prepare(
    `INSERT OR REPLACE INTO model_catalog
     (model_id, upstream_provider, vendor, display_name, capabilities_json, pricing_mode, unit_price_yuan, official_unit_usd, supported_params_json, enabled, probe_status, deprecated, pricing_status)
     VALUES ('doubao-seedance-1-0-pro-fast-251015', 'aihubmix', 'ByteDance', 'Seedance 1.0 Fast', '["video"]', 'per_second', 0.0674, 0.0062, '{"seconds":["4","5","8","10"],"sizes":["480x854","720x1280","1080x1920"],"protocol":"aihubmix_seedance"}', 1, 'verified', 0, 'priced')`
  ).run();

  const seenCalls = [];
  const origFetch = globalThis.fetch;
  globalThis.fetch = async (input, init = {}) => {
    const url = typeof input === "string" ? input : input.url;
    const body = init.body ? JSON.parse(String(init.body)) : null;
    seenCalls.push({ url, method: init.method || "GET", auth: init.headers?.Authorization, body });

    if (url.includes("klingai.com/v1/videos/image2video") && init.method === "POST") {
      return new Response(JSON.stringify({ code: 0, data: { task_id: "k_task_1", task_status: "submitted" } }), { status: 200 });
    }
    if (url.includes("klingai.com/v1/videos/image2video/k_task_1")) {
      return new Response(JSON.stringify({ code: 0, data: { task_id: "k_task_1", task_status: "succeed", task_result: { videos: [{ id: "k_vid_1", url: "https://cdn.example.com/k.mp4" }] } } }), { status: 200 });
    }
    if (url.includes("klingai.com/v1/videos/video-extend") && init.method === "POST") {
      return new Response(JSON.stringify({ code: 0, data: { task_id: "k_ext_1", task_status: "submitted" } }), { status: 200 });
    }
    if (url.includes("klingai.com/v1/videos/lip-sync") && init.method === "POST") {
      return new Response(JSON.stringify({ code: 0, data: { task_id: "k_ls_1", task_status: "submitted" } }), { status: 200 });
    }
    if (url.includes("ark.cn-beijing.volces.com/api/v3/contents/generations/tasks") && init.method === "POST") {
      return new Response(JSON.stringify({ id: "ark_task_1", status: "queued" }), { status: 200 });
    }
    if (url.includes("ark.cn-beijing.volces.com/api/v3/contents/generations/tasks/ark_task_1")) {
      return new Response(JSON.stringify({ id: "ark_task_1", status: "succeeded", content: { video_url: "https://cdn.example.com/ark.mp4", last_frame_url: "https://cdn.example.com/ark_last.jpg" } }), { status: 200 });
    }
    if (url.includes("mock-aihubmix.local/ai/v1/videos")) {
      return new Response(JSON.stringify({ id: "ahm_task_1", status: "queued", progress: 5 }), { status: 200 });
    }
    return new Response(JSON.stringify({ error: { message: "unexpected " + url } }), { status: 500 });
  };

  try {
    const call = async (env, method, reqPath, body = null, headers = {}) => {
      const req = new Request(`https://gw.local${reqPath}`, {
        method,
        headers: { "Content-Type": "application/json", ...headers },
        body: body ? JSON.stringify(body) : null,
      });
      const res = await worker.fetch(req, env, { waitUntil() {} });
      return { status: res.status, data: await res.json() };
    };

    // 1. Without official keys -> lip-sync returns 503 official_kling_required, video routes via AIHubMix
    const baseEnv = {
      DB,
      ENVIRONMENT: "test",
      ADMIN_SECRET: "adm_sec",
      AIHUBMIX_API_KEY: "ahm_key",
      AIHUBMIX_BASE_URL: "https://mock-aihubmix.local",
    };
    const capsOff = await call(baseEnv, "GET", "/v1/public/capabilities");
    assert.equal(capsOff.status, 200);
    assert.equal(capsOff.data.officialChannels.klingDirect, false);
    assert.equal(capsOff.data.supportedProFeatures.lipSync, false);
    assert.equal(capsOff.data.supportedProFeatures.lastFrameExtendFallback, true);

    const reg = await call(baseEnv, "POST", "/v1/account/register", { displayName: "official-tester" });
    const auth = { Authorization: `Bearer ${reg.data.userToken}` };
    sqlite.prepare("UPDATE users SET balance_micros = 100000000 WHERE id = ?").run(reg.data.userID);

    const lsBlocked = await call(baseEnv, "POST", "/v1/videos/lip-sync", { text: "你好" }, auth);
    assert.equal(lsBlocked.status, 503);
    assert.equal(lsBlocked.data.code, "official_kling_required");

    const fallbackVid = await call(baseEnv, "POST", "/v1/videos", {
      model: "kling-v3-omni",
      prompt: "城市夜景",
      seconds: "5",
      size: "720x1280",
      cameraControl: { zoom: 4 },
    }, { ...auth, "Idempotency-Key": "k-fallback-1" });
    assert.equal(fallbackVid.status, 200);
    assert.equal(fallbackVid.data.upstreamRoute, "aihubmix");
    assert.ok(seenCalls[0].body.prompt.includes("向前推进变焦"));

    // 2. With official Kling + Ark keys -> automatic official direct routing + native extend + lip-sync + lastFrameURL
    const officialEnv = {
      ...baseEnv,
      KLING_ACCESS_KEY: "kling_ak_1",
      KLING_SECRET_KEY: "kling_sk_1",
      VOLCENGINE_ARK_API_KEY: "ark_key_1",
    };
    const capsOn = buildOfficialChannelCapabilities(officialEnv);
    assert.equal(capsOn.officialChannels.klingDirect, true);
    assert.equal(capsOn.officialChannels.volcengineArkDirect, true);
    assert.equal(capsOn.supportedProFeatures.lipSync, true);
    assert.equal(capsOn.supportedProFeatures.motionBrush, true);

    const kSubmit = await call(officialEnv, "POST", "/v1/videos", {
      model: "kling-v3-omni",
      prompt: "人物微笑",
      seconds: "5",
      size: "720x1280",
      first_frame: "data:image/png;base64,AAAA",
      cameraControl: { pan: 3 },
      motionBrush: { strokes: [{ points: [{ x: 0.2, y: 0.2 }, { x: 0.8, y: 0.2 }] }] },
    }, { ...auth, "Idempotency-Key": "k-official-1" });
    assert.equal(kSubmit.status, 200);
    assert.equal(kSubmit.data.upstreamRoute, "kling_official");

    const kPoll = await call(officialEnv, "GET", `/v1/videos/${kSubmit.data.id}`, null, auth);
    assert.equal(kPoll.status, 200);
    assert.equal(kPoll.data.status, "completed");
    assert.equal(kPoll.data.upstreamVideoID, "k_vid_1");

    const kExt = await call(officialEnv, "POST", "/v1/videos/extend", {
      sourceJobID: kSubmit.data.id,
      prompt: "镜头继续推进",
      seconds: 5,
    }, { ...auth, "Idempotency-Key": "k-ext-1" });
    assert.equal(kExt.status, 200);
    assert.equal(kExt.data.mode, "native_kling_extend");

    const kLs = await call(officialEnv, "POST", "/v1/videos/lip-sync", {
      sourceJobID: kSubmit.data.id,
      text: "你好世界，欢迎来到 Yong！",
      voiceID: "zh-female-1",
    }, { ...auth, "Idempotency-Key": "k-ls-1" });
    assert.equal(kLs.status, 200);
    assert.equal(kLs.data.upstreamRoute, "kling_official");

    const arkSubmit = await call(officialEnv, "POST", "/v1/videos", {
      model: "doubao-seedance-1-0-pro-fast-251015",
      prompt: "奔跑",
      seconds: "5",
      size: "480x854",
      resolution: "480p",
      first_frame: "https://example.com/start.jpg",
    }, { ...auth, "Idempotency-Key": "ark-official-1" });
    assert.equal(arkSubmit.status, 200);
    assert.equal(arkSubmit.data.upstreamRoute, "volcengine_ark");

    const arkPoll = await call(officialEnv, "GET", `/v1/videos/${arkSubmit.data.id}`, null, auth);
    assert.equal(arkPoll.status, 200);
    assert.equal(arkPoll.data.status, "completed");
    assert.equal(arkPoll.data.lastFrameURL, "https://cdn.example.com/ark_last.jpg");
  } finally {
    globalThis.fetch = origFetch;
  }
});

test("getKlingOfficialConfig & buildKlingAuthToken prefer single API Key Bearer and default to api-beijing.klingai.com", async () => {
  const singleCfg = getKlingOfficialConfig({ KLING_API_KEY: "kling_cn_single_key" });
  assert.equal(singleCfg.authMode, "api_key");
  assert.equal(singleCfg.baseOrigin, "https://api-beijing.klingai.com");
  assert.equal(await buildKlingAuthToken(singleCfg), "kling_cn_single_key");

  const dualCfg = getKlingOfficialConfig({
    KLING_API_KEY: "kling_priority_key",
    KLING_ACCESS_KEY: "ak_old",
    KLING_SECRET_KEY: "sk_old",
  });
  assert.equal(dualCfg.authMode, "api_key");
  assert.equal(await buildKlingAuthToken(dualCfg), "kling_priority_key");

  const legacyCfg = getKlingOfficialConfig({
    KLING_ACCESS_KEY: "ak_old",
    KLING_SECRET_KEY: "sk_old",
  });
  assert.equal(legacyCfg.authMode, "jwt");
  assert.equal(legacyCfg.baseOrigin, "https://api-beijing.klingai.com");
  const jwt = await buildKlingAuthToken(legacyCfg, 1700000000);
  assert.equal(jwt.split(".").length, 3);
});
