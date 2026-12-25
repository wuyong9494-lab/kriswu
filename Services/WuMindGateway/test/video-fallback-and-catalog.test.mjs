import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import { DatabaseSync } from "node:sqlite";
import { fileURLToPath } from "node:url";
import test from "node:test";
import worker from "../src/index.js";
import {
  buildAIHubMixNativeVideoPayload,
  buildAIHubMixWan26VideoRequest,
  isRetiredVideoModel,
} from "../src/model-catalog.js";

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

test("buildAIHubMixNativeVideoPayload matches exact live AIHubMix /ai/v1/videos schemas", () => {
  const first = "data:image/jpeg;base64,/9j/FIRST==";
  const last = "data:image/jpeg;base64,/9j/LAST==";
  const ref = "data:image/jpeg;base64,/9j/REF==";

  // Kling 3.0 Omni: frame_images + input_references + integer duration + generate_audio
  const kling = buildAIHubMixNativeVideoPayload("kling-v3-omni", {
    prompt: "kling test",
    seconds: 5,
    size: "720x1280",
    aspectRatio: "9:16",
    resolution: "720p",
    firstFrame: first,
    lastFrame: last,
    referenceImages: [ref],
    wantAudio: true,
  });
  assert.equal(kling.duration, 5);
  assert.equal(kling.aspect_ratio, "9:16");
  assert.equal(kling.resolution, "720p");
  assert.equal(kling.generate_audio, true);
  assert.equal(kling.image, undefined);
  assert.equal(kling.frame_images.length, 2);
  assert.equal(kling.frame_images[0].frame_type, "first_frame");
  assert.equal(kling.frame_images[0].image_url.url, first);
  assert.equal(kling.frame_images[1].frame_type, "last_frame");
  assert.equal(kling.frame_images[1].image_url.url, last);
  assert.deepEqual(kling.input_references, [{ type: "image_url", url: ref }]);

  // Sora 2: STRICTLY size + duration (NO aspect_ratio, NO resolution)
  const sora = buildAIHubMixNativeVideoPayload("sora-2", {
    prompt: "sora test",
    seconds: 8,
    size: "720x1280",
    aspectRatio: "9:16",
    resolution: "720p",
    firstFrame: first,
    wantAudio: true,
  });
  assert.equal(sora.size, "720x1280");
  assert.equal(sora.duration, 8);
  assert.equal(sora.generate_audio, true);
  assert.equal("aspect_ratio" in sora, false);
  assert.equal("resolution" in sora, false);
  assert.equal(sora.frame_images[0].image_url.url, first);

  // Gemini Omni 1.2 & Veo 3.1 Fast: NO generate_audio
  const omni = buildAIHubMixNativeVideoPayload("gemini-omni-1.2-flash", {
    prompt: "omni test",
    seconds: 6,
    aspectRatio: "9:16",
    resolution: "720p",
    firstFrame: first,
    referenceImages: [ref],
    wantAudio: true,
  });
  assert.equal("generate_audio" in omni, false);
  assert.equal(omni.frame_images[0].frame_type, "first_frame");
  assert.equal(omni.input_references[0].url, ref);

  // MiniMax H3: uppercase 768P / 2K and NO generate_audio
  const h3 = buildAIHubMixNativeVideoPayload("minimax-h3", {
    prompt: "h3 test",
    seconds: 6,
    aspectRatio: "9:16",
    resolution: "720p",
    firstFrame: first,
    wantAudio: true,
  });
  assert.equal(h3.resolution, "768P");
  assert.equal("generate_audio" in h3, false);

  const h3HD = buildAIHubMixNativeVideoPayload("minimax-h3", {
    prompt: "h3 hd test",
    seconds: 6,
    aspectRatio: "9:16",
    resolution: "1080p",
  });
  assert.equal(h3HD.resolution, "2K");

  // Wan 2.6 I2V: frame_images + resolution ONLY (no aspect_ratio, no generate_audio)
  const wan26i = buildAIHubMixNativeVideoPayload("wan2.6-i2v", {
    prompt: "wan26 i2v",
    seconds: 5,
    aspectRatio: "9:16",
    resolution: "720p",
    firstFrame: first,
    referenceImages: [ref],
    wantAudio: true,
  });
  assert.equal("aspect_ratio" in wan26i, false);
  assert.equal("generate_audio" in wan26i, false);
  assert.equal("input_references" in wan26i, false);
  assert.equal(wan26i.frame_images.length, 1);

  // Wan 2.6 T2V: model + prompt + duration + size ONLY
  const wan26t = buildAIHubMixWan26VideoRequest(
    { provider: "aihubmix", baseOrigin: "https://aihubmix.com" },
    "wan2.6-t2v",
    "rainy night alley",
    5,
    "720x1280",
    first,
    true
  );
  assert.equal(wan26t.url, "https://aihubmix.com/ai/v1/videos");
  assert.equal(wan26t.payload.size, "720x1280");
  assert.equal("audio" in wan26t.payload, false);
  assert.equal("frame_images" in wan26t.payload, false);

  // Retired check
  assert.equal(isRetiredVideoModel("aihubmix", "veo-3.1-generate-preview"), true);
  assert.equal(isRetiredVideoModel("aihubmix", "veo-3.1-fast-generate-preview"), false);
  assert.equal(isRetiredVideoModel("openAI", "sora-2"), true);
  assert.equal(isRetiredVideoModel("aihubmix", "sora-2"), false);
});

test("AIHubMix unified /ai/v1/videos routing, face-lock retry, real-person error, and pending->completed polling", async () => {
  const sqlite = new DatabaseSync(":memory:");
  sqlite.exec(schemaSql);
  const DB = makeDB(sqlite);
  const originalFetch = globalThis.fetch;

  let seedanceComboCalls = 0;
  let klingPayload = null;
  let soraPayload = null;
  let happyWanPayload = null;
  let statusPolls = 0;

  globalThis.fetch = async (input, init = {}) => {
    const url = typeof input === "string" ? input : input.url;
    const method = (init.method || "GET").toUpperCase();
    const bodyText = init.body ? String(init.body) : "";

    if (url === "https://aihubmix.com/v1/models" && method === "GET") {
      return Response.json({
        data: [
          { id: "runway-gen4-turbo" },
          { id: "imagen-3.0-generate-002" },
          { id: "sora-2" },
          { id: "gemini-omni-1.2-flash" },
          { id: "doubao-seedance-2-0-fast-260128" },
          { id: "kling-v3-omni" },
          { id: "happywan" },
          { id: "wan3.0-video" },
          { id: "minimax-h3" },
        ],
      });
    }

    if (url === "https://aihubmix.com/ai/v1/videos" && method === "POST") {
      const parsed = JSON.parse(bodyText);
      if (parsed.model === "kling-v3-omni") {
        klingPayload = parsed;
        return Response.json({ id: "kling_native_1", status: "pending" });
      }
      if (parsed.model === "sora-2") {
        soraPayload = parsed;
        return Response.json({ id: "sora_native_1", status: "in_progress" });
      }
      if (parsed.model === "happywan") {
        happyWanPayload = parsed;
        return Response.json({ id: "happywan_1", status: "pending" });
      }
      if (parsed.model === "doubao-seedance-2-0-fast-260128") {
        if (parsed.prompt === "combo retry") {
          seedanceComboCalls += 1;
          if (parsed.frame_images && parsed.input_references) {
            return Response.json({
              error: { code: "unsupported_input_combination", message: "unsupported_input_combination" },
            }, { status: 400 });
          }
          assert.ok(parsed.frame_images?.length === 1, "must keep first_frame lock on retry");
          assert.equal(parsed.input_references, undefined);
          return Response.json({ id: "seed_retry_ok", status: "in_progress" });
        }
        if (parsed.prompt === "real person test") {
          if (parsed.frame_images || parsed.input_references || parsed.image_url || parsed.input_reference) {
            return Response.json({
              error: { code: "doubao_real_person_required", message: "This request uses a real-person image." },
            }, { status: 400 });
          }
          return Response.json({ id: "seed_rp_stripped_ok", status: "in_progress" });
        }
        assert.equal(parsed.image, undefined);
        return Response.json({ id: "seed_ok_1", status: "in_progress" });
      }
      return Response.json({ error: `unexpected model ${parsed.model}` }, { status: 400 });
    }

    if (url === "https://aihubmix.com/ai/v1/videos/kling_native_1" && method === "GET") {
      statusPolls += 1;
      return Response.json({
        id: "kling_native_1",
        status: "completed",
        output: [{ index: 0, type: "file", content_url: "https://aihubmix.com/ai/v1/videos/kling_native_1/content" }],
      });
    }

    if (url === "https://aihubmix.com/v1/videos" && method === "POST") {
      return Response.json({ error: "should NOT hit legacy /v1/videos" }, { status: 500 });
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
    const reg = await call("POST", "/v1/account/register", { displayName: "Flagship测试" });
    const authHdr = { Authorization: `Bearer ${reg.data.userToken}` };
    await call("POST", "/v1/admin/topup", {
      userID: reg.data.userID,
      amountYuan: 100,
      environment: "production",
      idempotencyKey: "flagship-fund",
    }, adminHdr);

    const disc = await call("POST", "/v1/admin/models/discover", { providers: ["aihubmix"] }, adminHdr);
    assert.equal(disc.status, 200);
    const kling = disc.data.models.find((m) => m.id === "kling-v3-omni");
    const happywan = disc.data.models.find((m) => m.id === "happywan");
    const wan3 = disc.data.models.find((m) => m.id === "wan3.0-video");
    const h3 = disc.data.models.find((m) => m.id === "minimax-h3");
    const runway = disc.data.models.find((m) => m.id === "runway-gen4-turbo");
    const imagen = disc.data.models.find((m) => m.id === "imagen-3.0-generate-002");
    assert.equal(kling.displayName, "可灵 3.0 Omni");
    assert.equal(kling.supportedParams.supportsFirstLastFrame, true);
    assert.equal(kling.supportedParams.supportsSubjectReference, true);
    assert.equal(happywan.displayName, "阿里 HappyWan");
    assert.ok(happywan.capabilities.includes("video"));
    assert.equal(wan3.supportedParams.supportsSubjectReference, true);
    assert.equal(h3.supportedParams.supportsNativeAudio, true);
    assert.equal(runway.supportedParams.supportsNativeAudio, false);
    assert.ok(!imagen.capabilities.includes("video"));

    await DB.prepare(`
      UPDATE model_catalog
      SET enabled = 1, probe_status = 'verified', pricing_status = 'priced', unit_price_yuan = 0.5, pricing_mode = 'per_second'
      WHERE model_id IN ('sora-2', 'doubao-seedance-2-0-fast-260128', 'kling-v3-omni', 'happywan')
    `).run();

    // 1. Kling 3.0 Omni routes to /ai/v1/videos with frame_images + input_references (NEVER legacy ignored image)
    const klingRes = await call("POST", "/v1/videos", {
      model: "kling-v3-omni",
      prompt: "kling native lock test",
      seconds: "5",
      size: "720x1280",
      sound: "on",
      first_frame: "data:image/jpeg;base64,/9j/KF==",
      last_frame: "data:image/jpeg;base64,/9j/END==",
      reference_images: ["data:image/jpeg;base64,/9j/PORTRAIT=="],
    }, { ...authHdr, "Idempotency-Key": "kling-native-1" });
    assert.equal(klingRes.status, 200);
    assert.equal(klingRes.data.endpoint, "https://aihubmix.com/ai/v1/videos");
    assert.equal(klingRes.data.status, "queued");
    assert.equal(klingPayload.frame_images.length, 2);
    assert.equal(klingPayload.input_references.length, 1);
    assert.equal(klingPayload.generate_audio, true);
    assert.equal(klingPayload.image, undefined);

    // Poll status picks up output[0].content_url
    const pollRes = await call("GET", `/v1/videos/${klingRes.data.id}`, null, authHdr);
    assert.equal(pollRes.status, 200);
    assert.equal(pollRes.data.status, "completed");
    assert.equal(statusPolls, 1);

    // 2. Sora 2 uses size + duration + frame_images (NO aspect_ratio / resolution)
    const soraRes = await call("POST", "/v1/videos", {
      model: "sora-2",
      prompt: "sora native test",
      seconds: "4",
      size: "720x1280",
      input_reference: "data:image/jpeg;base64,/9j/SORA==",
    }, { ...authHdr, "Idempotency-Key": "sora-native-1" });
    assert.equal(soraRes.status, 200);
    assert.equal("aspect_ratio" in soraPayload, false);
    assert.equal("resolution" in soraPayload, false);
    assert.equal(soraPayload.size, "720x1280");
    assert.equal(soraPayload.frame_images[0].image_url.url, "data:image/jpeg;base64,/9j/SORA==");

    // 3. Seedance unsupported_input_combination retry preserves frame_images!
    const seedRetry = await call("POST", "/v1/videos", {
      model: "doubao-seedance-2-0-fast-260128",
      prompt: "combo retry",
      seconds: "5",
      size: "720x1280",
      first_frame: "data:image/jpeg;base64,/9j/KF2==",
      reference_images: ["data:image/jpeg;base64,/9j/REF2=="],
    }, { ...authHdr, "Idempotency-Key": "seed-combo-1" });
    assert.equal(seedRetry.status, 200);
    assert.equal(seedanceComboCalls, 2);

    // 4. Seedance real-person rejection automatically strips image refs and retries once on the same model
    const seedRP = await call("POST", "/v1/videos", {
      model: "doubao-seedance-2-0-fast-260128",
      prompt: "real person test",
      seconds: "5",
      size: "720x1280",
      first_frame: "data:image/jpeg;base64,/9j/REAL==",
      reference_images: ["data:image/jpeg;base64,/9j/REALREF=="],
    }, { ...authHdr, "Idempotency-Key": "seed-rp-1" });
    assert.equal(seedRP.status, 200);
    assert.equal(seedRP.data.realPersonRefStripped, true);
    assert.equal(seedRP.data.model, "doubao-seedance-2-0-fast-260128");
    assert.equal(seedRP.data.upstreamJobID, "seed_rp_stripped_ok");

    // 4b. When caller explicitly opts out, still return structured doubao_real_person_required error
    const seedRPOptOut = await call("POST", "/v1/videos", {
      model: "doubao-seedance-2-0-fast-260128",
      prompt: "real person test",
      seconds: "5",
      size: "720x1280",
      first_frame: "data:image/jpeg;base64,/9j/REAL==",
      allowRealPersonTextFallback: false,
    }, { ...authHdr, "Idempotency-Key": "seed-rp-optout-1" });
    assert.equal(seedRPOptOut.status, 400);
    assert.equal(seedRPOptOut.data.code, "doubao_real_person_required");
    assert.ok(seedRPOptOut.data.error.includes("可灵 3.0 Omni"));

    // 5. HappyWan native call
    const hwRes = await call("POST", "/v1/videos", {
      model: "happywan",
      prompt: "happywan drama shot",
      seconds: "5",
      size: "720x1280",
      first_frame: "data:image/jpeg;base64,/9j/HW==",
    }, { ...authHdr, "Idempotency-Key": "hw-1" });
    assert.equal(hwRes.status, 200);
    assert.equal(happyWanPayload.generate_audio, true);
    assert.equal(happyWanPayload.frame_images[0].image_url.url, "data:image/jpeg;base64,/9j/HW==");
  } finally {
    globalThis.fetch = originalFetch;
  }
});

test("480p/720p/1080p multi-aspect video payload mapping & expressive TTS speed/instructions retry", async () => {
  const kling480 = buildAIHubMixNativeVideoPayload("kling-v3-omni", {
    prompt: "fast draft", seconds: 5, size: "480x854", aspectRatio: "3:4", resolution: "480p",
  });
  assert.equal(kling480.resolution, "480p");
  assert.equal(kling480.aspect_ratio, "3:4");

  const kling1080 = buildAIHubMixNativeVideoPayload("kling-v3-omni", {
    prompt: "cinema", seconds: 10, size: "1920x1080", aspectRatio: "16:9", resolution: "1080p",
  });
  assert.equal(kling1080.resolution, "1080p");
  assert.equal(kling1080.aspect_ratio, "16:9");

  const seedFast1080 = buildAIHubMixNativeVideoPayload("doubao-seedance-2-0-fast-260128", {
    prompt: "fast clamp", seconds: 5, size: "1080x1920", aspectRatio: "9:16", resolution: "1080p",
  });
  assert.equal(seedFast1080.resolution, "720p");

  const seedFast480 = buildAIHubMixNativeVideoPayload("doubao-seedance-2-0-fast-260128", {
    prompt: "fast sd", seconds: 5, size: "480x854", aspectRatio: "9:16", resolution: "480p",
  });
  assert.equal(seedFast480.resolution, "480p");

  const seedPro1080 = buildAIHubMixNativeVideoPayload("doubao-seedance-2-5-260628", {
    prompt: "pro hd", seconds: 8, size: "1080x1920", aspectRatio: "9:16", resolution: "1080p",
  });
  assert.equal(seedPro1080.resolution, "1080p");

  const sora1080Wide = buildAIHubMixNativeVideoPayload("sora-2", {
    prompt: "wide", seconds: 8, size: "1920x1080", aspectRatio: "16:9", resolution: "1080p",
  });
  assert.equal(sora1080Wide.size, "1792x1024");
  assert.equal("resolution" in sora1080Wide, false);
  assert.equal("aspect_ratio" in sora1080Wide, false);

  const sqlite = new DatabaseSync(":memory:");
  sqlite.exec(schemaSql);
  const DB = makeDB(sqlite);
  const originalFetch = globalThis.fetch;
  const ttsBodies = [];
  globalThis.fetch = async (input, init = {}) => {
    const url = typeof input === "string" ? input : input.url;
    if (url === "https://aihubmix.com/v1/audio/speech") {
      const parsed = JSON.parse(String(init.body || "{}"));
      ttsBodies.push(parsed);
      if (parsed.instructions) {
        return Response.json({ error: { message: "unknown parameter: instructions" } }, { status: 400 });
      }
      return new Response(new Uint8Array([0xff, 0xf1, 0x50, 0x80, 0x01, 0x00, 0xfc]), {
        status: 200,
        headers: { "Content-Type": "audio/aac" },
      });
    }
    return Response.json({ error: `unexpected ${url}` }, { status: 404 });
  };
  const env = {
    DB,
    ADMIN_SECRET: "adm_secret_2026",
    AIHUBMIX_API_KEY: "sk-test",
    WELCOME_BONUS_YUAN: "0",
    AUTO_CREDIT_PAUSED: "true",
    ALLOW_APPLE_PRODUCTION_IAP: "false",
  };
  try {
    const regRes = await worker.fetch(new Request("https://gw.test/v1/account/register", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ displayName: "TTS测试" }),
    }), env);
    const reg = await regRes.json();
    await worker.fetch(new Request("https://gw.test/v1/admin/topup", {
      method: "POST",
      headers: { "Content-Type": "application/json", "X-WuMind-Admin-Secret": "adm_secret_2026" },
      body: JSON.stringify({ userID: reg.userID, amountYuan: 10, environment: "production", idempotencyKey: "tts-fund" }),
    }), env);

    const ttsRes = await worker.fetch(new Request("https://gw.test/v1/audio/speech", {
      method: "POST",
      headers: { "Content-Type": "application/json", Authorization: `Bearer ${reg.userToken}` },
      body: JSON.stringify({
        model: "gpt-4o-mini-tts",
        input: "三号站的遥测信号，刚被人手动掐断了。",
        voice: "shimmer",
        format: "aac",
        speed: 1.18,
        instructions: "紧张悬疑，语尾微颤",
      }),
    }), env);
    assert.equal(ttsRes.status, 200);
    assert.equal(ttsBodies.length, 2);
    assert.equal(ttsBodies[0].speed, 1.18);
    assert.equal(ttsBodies[0].instructions, "紧张悬疑，语尾微颤");
    assert.equal("instructions" in ttsBodies[1], false);
    assert.equal(ttsBodies[1].speed, 1.18);
  } finally {
    globalThis.fetch = originalFetch;
  }
});

test("anti-Janus guard drops conflicting input_references on Wan 3.0/HappyWan when first_frame is present and deduplicates Kling refs", () => {
  const first = "data:image/jpeg;base64,/9j/FIRST_LOCKED==";
  const portrait = "data:image/jpeg;base64,/9j/PORTRAIT_STUDIO==";

  const wan3WithFrame = buildAIHubMixNativeVideoPayload("wan3.0-video", {
    prompt: "single head shot",
    seconds: 5,
    size: "720x1280",
    aspectRatio: "9:16",
    resolution: "720p",
    firstFrame: first,
    referenceImages: [portrait, first],
  });
  assert.equal(wan3WithFrame.frame_images.length, 1);
  assert.equal(wan3WithFrame.frame_images[0].image_url.url, first);
  assert.equal("input_references" in wan3WithFrame, false);

  const happyWanWithFrame = buildAIHubMixNativeVideoPayload("happywan", {
    prompt: "single head shot",
    seconds: 5,
    size: "720x1280",
    aspectRatio: "9:16",
    resolution: "720p",
    firstFrame: first,
    referenceImages: [portrait],
  });
  assert.equal(happyWanWithFrame.frame_images.length, 1);
  assert.equal("input_references" in happyWanWithFrame, false);

  const wan3NoFrame = buildAIHubMixNativeVideoPayload("wan3.0-video", {
    prompt: "r2v shot without first frame",
    seconds: 5,
    size: "720x1280",
    aspectRatio: "9:16",
    resolution: "720p",
    referenceImages: [portrait],
  });
  assert.equal("frame_images" in wan3NoFrame, false);
  assert.deepEqual(wan3NoFrame.input_references, [{ type: "image_url", url: portrait }]);

  const klingDupRef = buildAIHubMixNativeVideoPayload("kling-v3-omni", {
    prompt: "kling dedup",
    seconds: 5,
    size: "720x1280",
    aspectRatio: "9:16",
    resolution: "720p",
    firstFrame: first,
    referenceImages: [first, portrait],
  });
  assert.equal(klingDupRef.frame_images.length, 1);
  assert.deepEqual(klingDupRef.input_references, [{ type: "image_url", url: portrait }]);
});

