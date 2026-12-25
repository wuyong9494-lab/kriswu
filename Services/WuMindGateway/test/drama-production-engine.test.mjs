import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import test from "node:test";
import { DatabaseSync } from "node:sqlite";
import { fileURLToPath } from "node:url";

import worker from "../src/index.js";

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

test("POST /v1/drama/model-quality and GET /v1/drama/model-leaderboard rank by qualified cost per second", async () => {
  const sqlite = new DatabaseSync(":memory:");
  sqlite.exec(schemaSql);
  const env = {
    DB: makeDB(sqlite),
    ADMIN_SECRET: "adm_secret_2026",
    AIHUBMIX_API_KEY: "sk-test",
    OPEN_ALL_MODELS: "true",
    WELCOME_BONUS_YUAN: "0",
    AUTO_CREDIT_PAUSED: "true",
  };

  const reg = await (await worker.fetch(new Request("https://gw.test/v1/account/register", {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ displayName: "质量榜测试员" }),
  }), env)).json();

  const headers = { "Content-Type": "application/json", Authorization: `Bearer ${reg.userToken}` };

  // Model A: cheaper nominal price (¥0.5/s) but fails 4 out of 4 times
  for (let i = 0; i < 4; i++) {
    const r = await worker.fetch(new Request("https://gw.test/v1/drama/model-quality", {
      method: "POST",
      headers,
      body: JSON.stringify({ modelID: "cheap-flaky", sceneCategory: "多人对白", passed: false, qaScore: 0.3, billedSeconds: 5, costYuan: 2.5 }),
    }), env);
    assert.equal(r.status, 200);
  }
  // Model B: higher nominal price (¥0.8/s) but passes 4 out of 4 times
  for (let i = 0; i < 4; i++) {
    const r = await worker.fetch(new Request("https://gw.test/v1/drama/model-quality", {
      method: "POST",
      headers,
      body: JSON.stringify({ modelID: "reliable-pro", sceneCategory: "多人对白", passed: true, qaScore: 0.95, billedSeconds: 5, costYuan: 4.0 }),
    }), env);
    assert.equal(r.status, 200);
  }

  const lbRes = await worker.fetch(new Request("https://gw.test/v1/drama/model-leaderboard?category=%E5%A4%9A%E4%BA%BA%E5%AF%B9%E7%99%BD", {
    headers: { Authorization: `Bearer ${reg.userToken}` },
  }), env);
  assert.equal(lbRes.status, 200);
  const lb = await lbRes.json();
  assert.equal(lb.items.length, 2);
  assert.equal(lb.items[0].modelID, "reliable-pro", "Higher nominal price with high pass rate must rank #1 by qualified cost/sec");
  assert.ok(lb.items[0].effectiveQualifiedYuanPerSecond < lb.items[1].effectiveQualifiedYuanPerSecond);
});

test("POST /v1/videos rejects unsupported V2V and region_edit with HTTP 422 and zero charge", async () => {
  const sqlite = new DatabaseSync(":memory:");
  sqlite.exec(schemaSql);
  const env = {
    DB: makeDB(sqlite),
    ADMIN_SECRET: "adm_secret_2026",
    AIHUBMIX_API_KEY: "sk-test",
    OPEN_ALL_MODELS: "true",
    WELCOME_BONUS_YUAN: "0",
    AUTO_CREDIT_PAUSED: "true",
  };

  const reg = await (await worker.fetch(new Request("https://gw.test/v1/account/register", {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ displayName: "能力校验测试" }),
  }), env)).json();

  await worker.fetch(new Request("https://gw.test/v1/admin/topup", {
    method: "POST",
    headers: { "Content-Type": "application/json", "X-WuMind-Admin-Secret": "adm_secret_2026" },
    body: JSON.stringify({ userID: reg.userID, amountYuan: 30, environment: "production", idempotencyKey: "cap-fund" }),
  }), env);

  sqlite.prepare(
    `INSERT INTO model_catalog (model_id, display_name, upstream_provider, capabilities_json, pricing_mode, unit_price_yuan, pricing_status, probe_status, enabled, supported_params_json)
     VALUES ('doubao-seedance-2-6-flash', '即梦 Flash', 'aihubmix', '["video"]', 'per_second', 0.725, 'priced', 'verified', 1, '{"seconds":["4","5","6","8","10"],"supportedResolutions":["480p","720p","1080p"],"supportsInputReference":true}')`
  ).run();

  // V2V rejected on Seedance
  const v2vRes = await worker.fetch(new Request("https://gw.test/v1/videos", {
    method: "POST",
    headers: { "Content-Type": "application/json", Authorization: `Bearer ${reg.userToken}` },
    body: JSON.stringify({
      model: "doubao-seedance-2-6-flash",
      prompt: "古装换装",
      seconds: "5",
      size: "720x1280",
      reference_video_url: "https://example.com/live-acting.mp4",
    }),
  }), env);
  assert.equal(v2vRes.status, 422);
  const v2vBody = await v2vRes.json();
  assert.equal(v2vBody.code, "capability_not_supported");

  // region_edit rejected without Kling official direct
  const maskRes = await worker.fetch(new Request("https://gw.test/v1/videos", {
    method: "POST",
    headers: { "Content-Type": "application/json", Authorization: `Bearer ${reg.userToken}` },
    body: JSON.stringify({
      model: "doubao-seedance-2-6-flash",
      prompt: "修改皇帝表情",
      seconds: "5",
      size: "720x1280",
      region_edit: { normX: 0.2, normY: 0.1, normWidth: 0.4, normHeight: 0.3, editInstruction: "震惊" },
    }),
  }), env);
  assert.equal(maskRes.status, 422);

  const bal = sqlite.prepare("SELECT balance_micros FROM users WHERE id = ?").get(reg.userID);
  assert.equal(Number(bal.balance_micros), 30_000_000, "Zero balance must be deducted on 422 capability rejection");
});

test("Official Kling AK/SK exposes all 10 models in public catalog and resolves direct execution", async () => {
  const { getPublicCallableModels, resolveCatalogModelForExecution } = await import("../src/model-catalog.js");
  const { buildKlingOfficialVideoRequest } = await import("../src/official-video-providers.js");
  const sqlite = new DatabaseSync(":memory:");
  sqlite.exec(schemaSql);
  const env = {
    DB: makeDB(sqlite),
    ADMIN_SECRET: "adm_secret_2026",
    KLING_ACCESS_KEY: "ak_test_123456",
    KLING_SECRET_KEY: "sk_test_654321",
    KLING_BASE_URL: "https://api-beijing.klingai.com",
    OPEN_ALL_MODELS: "true",
  };

  const models = await getPublicCallableModels(env, [], () => new Set());
  const klingIDs = new Set(models.filter((m) => m.upstreamProvider === "kling_official").map((m) => m.id));
  for (const required of [
    "kling-v3",
    "kling-v3-omni",
    "kling-3.0-turbo",
    "kling-video-o1",
    "kling-v2-6",
    "kling-v2-5-turbo",
    "kling-v2-1-master",
    "kling-v2-1",
    "kling-v2-master",
    "kling-v1-6",
  ]) {
    assert.ok(klingIDs.has(required), `Expected ${required} in public callable Kling models`);
  }

  for (const id of ["kling-v3", "kling-v2-6", "kling-v2-5-turbo"]) {
    const resolved = await resolveCatalogModelForExecution(env, { pricing: [] }, id, "video", () => new Set());
    assert.equal(resolved.model.id, id);
    assert.equal(resolved.supply.style, "kling_official");
  }

  const req = buildKlingOfficialVideoRequest(
    { baseOrigin: "https://api-beijing.klingai.com" },
    "kling-3.0-turbo",
    { prompt: "测试", seconds: 5, resolution: "720p", wantAudio: true }
  );
  assert.equal(req.body.model_name, "kling-3.0-turbo");
  assert.equal(req.body.sound, "on");
  assert.equal(req.url, "https://api-beijing.klingai.com/v1/videos/text2video");
});

test("POST /v1/drama/model-quality deduplicates by jobID and uses authoritative settled cost", async () => {
  const sqlite = new DatabaseSync(":memory:");
  sqlite.exec(schemaSql);
  const env = {
    DB: makeDB(sqlite),
    ADMIN_SECRET: "adm_secret_2026",
    AIHUBMIX_API_KEY: "sk-test",
    OPEN_ALL_MODELS: "true",
    WELCOME_BONUS_YUAN: "0",
    AUTO_CREDIT_PAUSED: "true",
  };

  const reg = await (await worker.fetch(new Request("https://gw.test/v1/account/register", {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ displayName: "去重测试员" }),
  }), env)).json();

  sqlite.prepare(
    `INSERT INTO credit_reservations (id, user_id, idempotency_key, kind, model_id, reserved_micros, actual_micros, status, expires_epoch)
     VALUES ('res-job-1', ?, 'idem-job-1', 'video', 'kling-v3', 5000000, 3250000, 'settled', 1999999999)`
  ).run(reg.userID);
  sqlite.prepare(
    `INSERT INTO video_jobs (id, user_id, upstream_job_id, upstream_route, model_id, reservation_id, seconds, size, status, progress, is_admin_exempt, estimated_cost_micros)
     VALUES ('job-dedup-1', ?, 'up-1', 'kling_official', 'kling-v3', 'res-job-1', '5', '720x1280', 'completed', 100, 0, 5000000)`
  ).run(reg.userID);

  const headers = { "Content-Type": "application/json", Authorization: `Bearer ${reg.userToken}` };
  for (let i = 0; i < 3; i++) {
    const r = await worker.fetch(new Request("https://gw.test/v1/drama/model-quality", {
      method: "POST",
      headers,
      body: JSON.stringify({
        jobID: "job-dedup-1",
        modelID: "client-wrong-model",
        sceneCategory: "多人对白",
        passed: i === 2,
        qaScore: i === 2 ? 0.92 : 0.4,
        billedSeconds: 99,
        costYuan: 99.0,
        failureReason: i === 2 ? null : "台词反转",
      }),
    }), env);
    assert.equal(r.status, 200);
    const body = await r.json();
    assert.equal(body.deduplicated, i > 0);
    assert.equal(body.settlementVerified, true);
    assert.equal(body.modelID, "kling-v3");
    assert.equal(body.costYuan, 3.25);
  }

  const statRow = sqlite.prepare(
    "SELECT attempts, passed_count, total_billed_seconds, total_cost_micros FROM model_quality_stats WHERE model_id = 'kling-v3' AND scene_category = '多人对白'"
  ).get();
  assert.equal(statRow.attempts, 1, "Repeated QA on the same jobID must NOT inflate attempts");
  assert.equal(statRow.passed_count, 1);
  assert.equal(statRow.total_billed_seconds, 5);
  assert.equal(statRow.total_cost_micros, 3250000);

  const sampleRow = sqlite.prepare(
    "SELECT upstream_route, failure_reason FROM model_quality_samples WHERE job_id = 'job-dedup-1'"
  ).get();
  assert.equal(sampleRow.upstream_route, "kling_official");
  assert.equal(sampleRow.failure_reason, null);
});

