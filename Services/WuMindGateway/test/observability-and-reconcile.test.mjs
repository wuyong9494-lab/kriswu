import test from "node:test";
import assert from "node:assert/strict";
import { DatabaseSync } from "node:sqlite";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

import gateway from "../src/index.js";
import {
  summarizeCatalogTierCoverage,
  computeLedgerReconciliationReport,
  evaluateAndEmitGatewayAlerts,
} from "../src/observability.js";
import { ensureSchemaUpgraded } from "../src/schema-upgrade.js";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const SCHEMA_SQL = fs.readFileSync(path.join(__dirname, "..", "schema.sql"), "utf8");

function createMockD1() {
  const db = new DatabaseSync(":memory:");
  db.exec(SCHEMA_SQL);
  return {
    prepare(sql) {
      return {
        _params: [],
        bind(...params) {
          this._params = params;
          return this;
        },
        async first() {
          const stmt = db.prepare(sql);
          return stmt.get(...this._params) ?? null;
        },
        async all() {
          const stmt = db.prepare(sql);
          return { results: stmt.all(...this._params) };
        },
        async run() {
          const stmt = db.prepare(sql);
          const info = stmt.run(...this._params);
          return { success: true, meta: { changes: Number(info.changes || 0) } };
        },
      };
    },
    async batch(stmts) {
      const out = [];
      for (const s of stmts) out.push(await s.run());
      return out;
    },
  };
}

function makeEnv(db, overrides = {}) {
  return {
    DB: db,
    ADMIN_SECRET: "admin-secret-test",
    AUTO_CREDIT_PAUSED: "true",
    ALLOW_APPLE_PRODUCTION_IAP: "false",
    ...overrides,
  };
}

test("summarizeCatalogTierCoverage separates all 5 capability tiers accurately", () => {
  const models = [
    { id: "qwen-flash", capabilities: ["chat"], supportsThinking: false, supportedParams: { supportsVision: false }, enabled: true },
    { id: "deepseek-reasoner", capabilities: ["chat"], supportsThinking: true, supportedParams: { supportsVision: false }, enabled: true },
    { id: "gpt-4o", capabilities: ["chat"], supportsThinking: false, supportedParams: { supportsVision: true }, enabled: true },
    { id: "gemini-3.1-flash-image", capabilities: ["text_to_image", "image_edit"], enabled: true },
  ];
  const summary = summarizeCatalogTierCoverage(models);
  assert.equal(summary.capabilitySource, "gateway_verified");
  assert.deepEqual(summary.coveredTiers, ["fast", "reasoning", "vision", "image"]);
  assert.deepEqual(summary.missingTiers, ["video"]);
  assert.equal(summary.recommendedByTier.fast, "qwen-flash");
  assert.equal(summary.recommendedByTier.reasoning, "deepseek-reasoner");
  assert.equal(summary.recommendedByTier.vision, "gpt-4o");
  assert.equal(summary.recommendedByTier.image, "gemini-3.1-flash-image");
  assert.equal(summary.recommendedByTier.video, null);
});

test("POST /v1/telemetry/client ingests non-PII MetricKit summary and exposes 7d rollup in /v1/admin/observability", async () => {
  const db = createMockD1();
  const env = makeEnv(db);

  // Unauthenticated telemetry submissions must be rejected (401) to prevent public D1 spam
  const unauthRes = await gateway.fetch(
    new Request("https://gw.test/v1/telemetry/client", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ appVersion: "1.2", buildNumber: "723" }),
    }),
    env,
    { waitUntil() {} }
  );
  assert.equal(unauthRes.status, 401);

  // Register a valid user session first
  const regRes = await gateway.fetch(
    new Request("https://gw.test/v1/account/register", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ displayName: "MetricKit Tester" }),
    }),
    env,
    { waitUntil() {} }
  );
  assert.equal(regRes.status, 200);
  const reg = await regRes.json();

  const ingestRes = await gateway.fetch(
    new Request("https://gw.test/v1/telemetry/client", {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        Authorization: `Bearer ${reg.userToken}`,
      },
      body: JSON.stringify({
        appVersion: "1.2",
        buildNumber: "723",
        osVersion: "iOS 26.5",
        deviceClass: "iPhone",
        hangCount: 2,
        maxHangMs: 640,
        crashCount: 0,
        peakMemoryMB: 412,
        launchP50Ms: 520,
      }),
    }),
    env,
    { waitUntil() {} }
  );
  assert.equal(ingestRes.status, 200);
  const ingestBody = await ingestRes.json();
  assert.equal(ingestBody.ok, true);

  const obsRes = await gateway.fetch(
    new Request("https://gw.test/v1/admin/observability", {
      headers: { "X-WuMind-Admin-Secret": "admin-secret-test" },
    }),
    env,
    { waitUntil() {} }
  );
  assert.equal(obsRes.status, 200);
  const obs = await obsRes.json();
  assert.equal(obs.ok, true);
  assert.equal(obs.clientTelemetry7d.samples, 1);
  assert.equal(obs.clientTelemetry7d.totalHangs, 2);
  assert.equal(obs.clientTelemetry7d.maxHangMs, 640);
  assert.equal(obs.clientTelemetry7d.peakMemoryMB, 412);
  assert.equal(obs.reconciliation.status, "balanced");
  assert.equal(obs.tierCoverage.capabilitySource, "gateway_verified");
});

test("computeLedgerReconciliationReport detects drift, negative accounts, and stale reservations", async () => {
  const db = createMockD1();
  const env = makeEnv(db);
  await ensureSchemaUpgraded(env);

  // Balanced user: recharged 10元, spent 3元, balance 6元 + reserved 1元 = 7元 net
  await db
    .prepare(
      `INSERT INTO users (id, token_hash, display_name, balance_micros, reserved_micros, total_recharged_micros, total_spent_micros)
       VALUES ('WM-OK', 'hash_ok', 'Balanced', 6000000, 1000000, 10000000, 3000000)`
    )
    .run();

  const clean = await computeLedgerReconciliationReport(env);
  assert.equal(clean.status, "balanced");
  assert.equal(clean.production.driftMicros, 0);
  assert.equal(clean.negativeAccounts.length, 0);

  // Introduce negative post-refund balance + drift + expired reservation
  await db
    .prepare(
      `INSERT INTO users (id, token_hash, display_name, balance_micros, reserved_micros, total_recharged_micros, total_spent_micros)
       VALUES ('WM-DRIFT', 'hash_drift', 'Drifted', -500000, 0, 1000000, 1000000)`
    )
    .run();
  await db
    .prepare(
      `INSERT INTO credit_reservations (id, user_id, kind, reserved_micros, status, expires_epoch)
       VALUES ('res_stale_1', 'WM-OK', 'chat', 1000000, 'reserved', 100)`
    )
    .run();

  const drifted = await computeLedgerReconciliationReport(env);
  assert.equal(drifted.status, "drift_detected");
  assert.equal(drifted.production.driftMicros, -500000);
  assert.equal(drifted.negativeAccounts.length, 1);
  assert.equal(drifted.negativeAccounts[0].userID, "WM-DRIFT");
  assert.equal(drifted.staleReservations.count, 1);
  assert.ok(drifted.issues.length >= 3);

  // Admin HTTP endpoint requires secret and returns same report
  const unauth = await gateway.fetch(new Request("https://gw.test/v1/admin/billing/reconcile-report"), env, { waitUntil() {} });
  assert.equal(unauth.status, 401);
  const authRes = await gateway.fetch(
    new Request("https://gw.test/v1/admin/billing/reconcile-report", {
      headers: { "X-WuMind-Admin-Secret": "admin-secret-test" },
    }),
    env,
    { waitUntil() {} }
  );
  assert.equal(authRes.status, 200);
  const authBody = await authRes.json();
  assert.equal(authBody.status, "drift_detected");
});

test("evaluateAndEmitGatewayAlerts deduplicates webhook alerts within cooldown window", async () => {
  const db = createMockD1();
  const dispatchedPayloads = [];
  const origFetch = globalThis.fetch;
  globalThis.fetch = async (url, init) => {
    dispatchedPayloads.push({ url, body: JSON.parse(init.body) });
    return new Response("ok", { status: 200 });
  };
  try {
    const env = makeEnv(db, {
      ALERT_WEBHOOK_URL: "https://hooks.example.test/wumind",
      ALERT_COOLDOWN_SECONDS: "3600",
    });
    await ensureSchemaUpgraded(env);

    const first = await evaluateAndEmitGatewayAlerts(env, { models: [] });
    assert.ok(first.dispatched.length >= 1);
    assert.equal(dispatchedPayloads.length, first.dispatched.length);

    // Second evaluation immediately inside cooldown must suppress duplicate webhook dispatches
    const second = await evaluateAndEmitGatewayAlerts(env, { models: [] });
    assert.equal(second.dispatched.length, 0);
    assert.equal(dispatchedPayloads.length, first.dispatched.length);
  } finally {
    globalThis.fetch = origFetch;
  }
});

test("GET /v1/public/models includes gateway_verified capabilitySource and tierSummary", async () => {
  const db = createMockD1();
  const env = makeEnv(db);
  const res = await gateway.fetch(new Request("https://gw.test/v1/public/models"), env, { waitUntil() {} });
  assert.equal(res.status, 200);
  const body = await res.json();
  assert.equal(body.capabilitySource, "gateway_verified");
  assert.ok(body.tierSummary && Array.isArray(body.tierSummary.missingTiers));
});
