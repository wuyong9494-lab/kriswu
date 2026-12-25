import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import test from "node:test";
import { DatabaseSync } from "node:sqlite";
import { fileURLToPath } from "node:url";

import worker from "../src/index.js";
import {
  VERIFIED_AIHUBMIX_OFFICIAL_PRICING_USD,
  buildAIHubMixNativeVideoPayload,
} from "../src/model-catalog.js";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const schemaSql = fs.readFileSync(path.join(__dirname, "../schema.sql"), "utf8");

function makeDB(sqlite) {
  return {
    prepare(sql) {
      let args = [];
      const stmt = {
        bind(...values) {
          args = values;
          return stmt;
        },
        async first() {
          return sqlite.prepare(sql).get(...args) ?? null;
        },
        async all() {
          return { results: sqlite.prepare(sql).all(...args) };
        },
        async run() {
          const info = sqlite.prepare(sql).run(...args);
          return { success: true, meta: { changes: Number(info.changes || 0), last_row_id: Number(info.lastInsertRowid || 0) } };
        },
      };
      return stmt;
    },
    async batch(statements) {
      const out = [];
      for (const s of statements) {
        out.push(await s.run());
      }
      return out;
    },
  };
}

test("GET /v1/videos lists active and historical jobs with strict per-user isolation", async () => {
  const sqlite = new DatabaseSync(":memory:");
  sqlite.exec(schemaSql);
  const DB = makeDB(sqlite);
  const env = {
    DB,
    ADMIN_SECRET: "adm_secret_2026",
    AIHUBMIX_API_KEY: "sk-test",
    OPEN_ALL_MODELS: "true",
    WELCOME_BONUS_YUAN: "0",
    AUTO_CREDIT_PAUSED: "true",
  };

  const regA = await (await worker.fetch(new Request("https://gw.test/v1/account/register", {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ displayName: "导演A" }),
  }), env)).json();
  const regB = await (await worker.fetch(new Request("https://gw.test/v1/account/register", {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ displayName: "导演B" }),
  }), env)).json();

  sqlite.prepare(
    `INSERT INTO video_jobs (id, user_id, upstream_job_id, upstream_route, upstream_base_url, model_id, reservation_id, seconds, size, status, progress, estimated_cost_micros, created_at, updated_at)
     VALUES
     ('JOB-A-RUN', ?, 'up-1', 'aihubmix', 'https://aihubmix.com', 'kling-v3-omni', 'res-1', 5, '720x1280', 'in_progress', 45, 4500000, '2026-12-25 01:00:00', '2026-12-25 01:00:10'),
     ('JOB-A-DONE', ?, 'up-2', 'aihubmix', 'https://aihubmix.com', 'wan3.0-video', 'res-2', 5, '720x1280', 'completed', 100, 3000000, '2026-12-25 00:50:00', '2026-12-25 00:51:00'),
     ('JOB-B-RUN', ?, 'up-3', 'aihubmix', 'https://aihubmix.com', 'kling-v3-omni', 'res-3', 5, '720x1280', 'queued', 5, 4500000, '2026-12-25 01:05:00', '2026-12-25 01:05:00')`
  ).run(regA.userID, regA.userID, regB.userID);

  // Unauthenticated rejected
  const unauthRes = await worker.fetch(new Request("https://gw.test/v1/videos"), env);
  assert.equal(unauthRes.status, 401);

  // All jobs for user A (excludes user B)
  const allRes = await worker.fetch(new Request("https://gw.test/v1/videos", {
    headers: { Authorization: `Bearer ${regA.userToken}` },
  }), env);
  assert.equal(allRes.status, 200);
  const allData = await allRes.json();
  assert.deepEqual(allData.jobs.map((j) => j.id), ["JOB-A-RUN", "JOB-A-DONE"]);

  // Active-only jobs for user A
  const activeRes = await worker.fetch(new Request("https://gw.test/v1/videos?status=active", {
    headers: { Authorization: `Bearer ${regA.userToken}` },
  }), env);
  assert.equal(activeRes.status, 200);
  const activeData = await activeRes.json();
  assert.deepEqual(activeData.jobs.map((j) => j.id), ["JOB-A-RUN"]);
  assert.equal(activeData.jobs[0].estimatedCostYuan, 4.5);
});

test("POST /v1/videos with allowRealPersonTextFallback=false refuses to drop reference images and releases credit reservation", async () => {
  const sqlite = new DatabaseSync(":memory:");
  sqlite.exec(schemaSql);
  const DB = makeDB(sqlite);
  const originalFetch = globalThis.fetch;
  let videoPostCount = 0;

  globalThis.fetch = async (input) => {
    const url = typeof input === "string" ? input : input.url;
    if (url.endsWith("/ai/v1/videos")) {
      videoPostCount += 1;
      return Response.json(
        { error: { code: "doubao_real_person_required", message: "Real person verification required" } },
        { status: 400 }
      );
    }
    return Response.json({ error: `unexpected ${url}` }, { status: 404 });
  };

  const env = {
    DB,
    ADMIN_SECRET: "adm_secret_2026",
    AIHUBMIX_API_KEY: "sk-test",
    OPEN_ALL_MODELS: "true",
    WELCOME_BONUS_YUAN: "0",
    AUTO_CREDIT_PAUSED: "true",
  };

  try {
    const reg = await (await worker.fetch(new Request("https://gw.test/v1/account/register", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ displayName: "锁脸严控用户" }),
    }), env)).json();

    await worker.fetch(new Request("https://gw.test/v1/admin/topup", {
      method: "POST",
      headers: { "Content-Type": "application/json", "X-WuMind-Admin-Secret": "adm_secret_2026" },
      body: JSON.stringify({ userID: reg.userID, amountYuan: 50, environment: "production", idempotencyKey: "strict-fund" }),
    }), env);

    sqlite.prepare(
      `INSERT INTO model_catalog (model_id, display_name, upstream_provider, capabilities_json, pricing_mode, unit_price_yuan, pricing_status, probe_status, enabled, supported_params_json)
       VALUES ('doubao-seedance-2-6-flash', '即梦 Seedance 2.6 Flash（官方省钱）', 'aihubmix', '["video"]', 'per_second', 0.725, 'priced', 'verified', 1, '{"seconds":["4","5","6","8","10","12"],"supportedResolutions":["480p","720p","1080p"],"supportsInputReference":true,"supportsNativeAudio":true}')`
    ).run();

    const submitRes = await worker.fetch(new Request("https://gw.test/v1/videos", {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        Authorization: `Bearer ${reg.userToken}`,
        "Idempotency-Key": "strict-norefdrop-1",
      },
      body: JSON.stringify({
        model: "doubao-seedance-2-6-flash",
        prompt: "古风金殿问罪",
        seconds: "5",
        size: "720x1280",
        resolution: "720p",
        first_frame: "data:image/jpeg;base64,/9j/FACE_LOCK==",
        allowRealPersonTextFallback: false,
      }),
    }), env);

    assert.equal(submitRes.status >= 400, true);
    assert.equal(videoPostCount, 1, "Must NOT retry silently without reference image when allowRealPersonTextFallback=false");

    const balRow = sqlite.prepare("SELECT balance_micros FROM users WHERE id = ?").get(reg.userID);
    assert.equal(Number(balRow.balance_micros), 50_000_000, "Full reservation must be refunded cleanly on strict real-person block");
  } finally {
    globalThis.fetch = originalFetch;
  }
});

test("Seedance 2.6 Flash pricing tiers and native payload construction", () => {
  const flashPrice = VERIFIED_AIHUBMIX_OFFICIAL_PRICING_USD["doubao-seedance-2-6-flash"];
  assert.ok(flashPrice);
  assert.equal(flashPrice.mode, "per_second");
  assert.equal(flashPrice.resUSD["720p"], 0.0667);
  assert.equal(flashPrice.resUSD["1080p"], 0.1338);

  const payload = buildAIHubMixNativeVideoPayload("doubao-seedance-2-6-flash", {
    prompt: "太和金殿五人权谋对峙",
    seconds: 6,
    size: "720x1280",
    aspectRatio: "9:16",
    resolution: "720p",
    wantAudio: true,
  });
  assert.equal(payload.model, "doubao-seedance-2-6-flash");
  assert.equal(payload.duration, 6);
  assert.equal(payload.resolution, "720p");
  assert.equal(payload.aspect_ratio, "9:16");
  assert.equal(payload.generate_audio, true);
});
