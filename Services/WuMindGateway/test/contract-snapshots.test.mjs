/**
 * Batch F3 — Swift <-> JS cross-language contract snapshots.
 *
 * Drives the REAL Gateway worker for the payloads the iOS client decodes and compares their
 * JSON *shape* (keys + JSON types, arrays unioned) against golden fixtures committed under
 * `Tests/ShiftCoreTests/Fixtures/GatewayContracts/`. The Swift suite `GatewayContractTests`
 * decodes those exact fixtures with the production `Decodable` models, so any Gateway field
 * rename / removal / type change fails CI in seconds instead of on a user's device.
 *
 * Regenerate after an intentional contract change:
 *   UPDATE_CONTRACT_FIXTURES=1 node --test Services/WuMindGateway/test/contract-snapshots.test.mjs
 */
import assert from "node:assert/strict";
import test from "node:test";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { DatabaseSync } from "node:sqlite";
import gateway from "../src/index.js";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const SCHEMA_SQL = fs.readFileSync(path.join(__dirname, "..", "schema.sql"), "utf8");
const FIXTURE_DIR = path.join(__dirname, "..", "..", "..", "Tests", "ShiftCoreTests", "Fixtures", "GatewayContracts");
const UPDATE = process.env.UPDATE_CONTRACT_FIXTURES === "1";
const MAX_ARRAY_ITEMS = 3;

function makeDB(sqlite) {
  return {
    prepare(sql) {
      let args = [];
      const stmt = {
        bind(...v) { args = v; return stmt; },
        async first() { return sqlite.prepare(sql).get(...args) ?? null; },
        async all() { return { results: sqlite.prepare(sql).all(...args) }; },
        async run() {
          const info = sqlite.prepare(sql).run(...args);
          return { success: true, meta: { changes: Number(info.changes || 0) } };
        },
        _execSync() {
          const info = sqlite.prepare(sql).run(...args);
          return { success: true, meta: { changes: Number(info.changes || 0) } };
        },
      };
      return stmt;
    },
    async batch(stmts) {
      sqlite.exec("BEGIN IMMEDIATE");
      try {
        const res = stmts.map((s) => s._execSync());
        sqlite.exec("COMMIT");
        return res;
      } catch (e) {
        sqlite.exec("ROLLBACK");
        throw e;
      }
    },
  };
}

/** Replace volatile values (ids, tokens, timestamps) so fixtures are stable and secret-free. */
function sanitize(value, key = "") {
  if (Array.isArray(value)) return value.slice(0, MAX_ARRAY_ITEMS).map((v) => sanitize(v, key));
  if (value && typeof value === "object") {
    const out = {};
    for (const k of Object.keys(value).sort()) out[k] = sanitize(value[k], k);
    return out;
  }
  if (typeof value === "string") {
    if (/token|secret|password/i.test(key)) return "<redacted>";
    if (/^\d{4}-\d{2}-\d{2}[ T]\d{2}:\d{2}:\d{2}/.test(value)) return "2026-01-01T00:00:00Z";
    if (/^(userID|wumindUserID|id)$/i.test(key) && /^[0-9a-f-]{20,}$/i.test(value)) return "00000000-0000-4000-8000-000000000000";
  }
  if (typeof value === "number" && /epoch|At$|Ms$/i.test(key)) return 0;
  return value;
}

/** JSON shape: object -> sorted keys with child shapes; array -> union of element shapes. */
function shapeOf(value) {
  if (value === null) return "null";
  if (Array.isArray(value)) {
    if (value.length === 0) return ["empty"];
    return [value.map(shapeOf).reduce(mergeShapes)];
  }
  if (typeof value === "object") {
    const out = {};
    for (const k of Object.keys(value).sort()) out[k] = shapeOf(value[k]);
    return out;
  }
  return typeof value;
}

function mergeShapes(a, b) {
  if (JSON.stringify(a) === JSON.stringify(b)) return a;
  if (a && b && typeof a === "object" && typeof b === "object" && !Array.isArray(a) && !Array.isArray(b)) {
    const out = {};
    for (const k of [...new Set([...Object.keys(a), ...Object.keys(b)])].sort()) {
      out[k] = k in a && k in b ? mergeShapes(a[k], b[k]) : (a[k] ?? b[k]);
    }
    return out;
  }
  if (Array.isArray(a) && Array.isArray(b)) {
    if (a[0] === "empty") return b;
    if (b[0] === "empty") return a;
    return [mergeShapes(a[0], b[0])];
  }
  const set = new Set([a, b].flatMap((s) => (typeof s === "string" ? s.split("|") : [JSON.stringify(s)])));
  return [...set].sort().join("|");
}

function checkContract(name, liveBody) {
  const live = sanitize(liveBody);
  const file = path.join(FIXTURE_DIR, `${name}.json`);
  if (UPDATE || !fs.existsSync(file)) {
    if (!UPDATE) assert.fail(`Missing contract fixture ${file}. Run with UPDATE_CONTRACT_FIXTURES=1 to create it.`);
    fs.mkdirSync(FIXTURE_DIR, { recursive: true });
    fs.writeFileSync(file, JSON.stringify(live, null, 2) + "\n");
    return;
  }
  const golden = JSON.parse(fs.readFileSync(file, "utf8"));
  assert.deepEqual(
    shapeOf(live),
    shapeOf(golden),
    `Gateway contract drift for ${name}. If intentional, regenerate fixtures with UPDATE_CONTRACT_FIXTURES=1 ` +
      "and make sure GatewayContractTests (Swift) still decodes them.",
  );
}

async function call(env, method, pathname, { token, admin, body } = {}) {
  const headers = { "Content-Type": "application/json" };
  if (token) headers.Authorization = `Bearer ${token}`;
  if (admin) headers["X-Admin-Secret"] = env.ADMIN_SECRET;
  const res = await gateway.fetch(
    new Request(`https://gw.test${pathname}`, {
      method,
      headers,
      body: body === undefined ? undefined : JSON.stringify(body),
    }),
    env,
    { waitUntil() {} },
  );
  const text = await res.text();
  let json;
  try { json = JSON.parse(text); } catch { json = { raw: text }; }
  return { status: res.status, json };
}

test("Gateway payloads decoded by the iOS client match the committed contract fixtures", async () => {
  const sqlite = new DatabaseSync(":memory:");
  sqlite.exec(SCHEMA_SQL);
  const env = {
    DB: makeDB(sqlite),
    ADMIN_SECRET: "contract-admin-secret",
    DEEPSEEK_API_KEY: "sk-contract-fixture-only",
    AUTO_CREDIT_PAUSED: "true",
    ALLOW_APPLE_PRODUCTION_IAP: "false",
  };
  sqlite.prepare(
    `INSERT OR REPLACE INTO model_catalog (
       model_id, upstream_provider, vendor, display_name, capabilities_json,
       pricing_mode, input_price_per_million, output_price_per_million,
       enabled, probe_status, pricing_status, deprecated
     ) VALUES ('deepseek-chat', 'deepSeek', 'deepSeek', 'DeepSeek Chat', '["chat"]',
               'token', 2.0, 8.0, 1, 'verified', 'priced', 0)`,
  ).run();

  const reg = await call(env, "POST", "/v1/account/register", { body: { displayName: "契约测试", registeredRole: "user" } });
  assert.equal(reg.status, 200, JSON.stringify(reg.json));
  checkContract("account_register", reg.json);
  const token = reg.json.userToken;
  assert.ok(token, "register must return userToken");

  const me = await call(env, "GET", "/v1/account/me", { token });
  assert.equal(me.status, 200, JSON.stringify(me.json));
  checkContract("account_me", me.json);

  const config = await call(env, "GET", "/v1/public/config");
  assert.equal(config.status, 200, JSON.stringify(config.json));
  checkContract("public_config", config.json);

  const models = await call(env, "GET", "/v1/public/models");
  assert.equal(models.status, 200, JSON.stringify(models.json));
  assert.ok(Array.isArray(models.json.models) && models.json.models.length > 0);
  checkContract("public_models", models.json);

  const created = await call(env, "POST", "/v1/works", {
    token,
    body: { id: "WRK-CONTRACT-1", workType: "ppt", title: "契约样例", prompt: "季度汇报", modelID: "deepseek-chat", status: "completed", progress: 100 },
  });
  assert.equal(created.status, 200, JSON.stringify(created.json));
  checkContract("works_create", created.json);

  const works = await call(env, "GET", "/v1/works?limit=80&offset=0", { token });
  assert.equal(works.status, 200, JSON.stringify(works.json));
  assert.ok(Array.isArray(works.json.works) && works.json.works.length === 1);
  checkContract("works_list", works.json);

  const sched = await call(env, "POST", "/v1/schedules", {
    token,
    body: {
      id: "sched-contract-1",
      title: "每日晨报",
      prompt: "总结今天核心待办",
      modelID: "deepseek-chat",
      intervalMinutes: 1440,
      recurrenceKind: "daily",
      timezone: "Asia/Shanghai",
      scheduleHour: 8,
      scheduleMinute: 30,
      scheduleWeekday: 0,
      executionMode: "reminder",
      enabled: true,
      nextRunEpoch: Math.floor(Date.UTC(2026, 11, 2, 0, 30) / 1000),
    },
  });
  assert.equal(sched.status, 200, JSON.stringify(sched.json));
  checkContract("schedules_upsert", sched.json);

  const schedules = await call(env, "GET", "/v1/schedules", { token });
  assert.equal(schedules.status, 200, JSON.stringify(schedules.json));
  assert.ok(Array.isArray(schedules.json.schedules) && schedules.json.schedules.length === 1);
  checkContract("schedules_list", schedules.json);
});

test("contract shape helper detects renames, removals and type changes", () => {
  const base = { a: 1, b: "x", c: [{ d: true }] };
  assert.deepEqual(shapeOf(base), shapeOf({ a: 2, b: "y", c: [{ d: false }, { d: true }] }));
  assert.notDeepEqual(shapeOf(base), shapeOf({ a: 1, bb: "x", c: [{ d: true }] }));
  assert.notDeepEqual(shapeOf(base), shapeOf({ a: 1, c: [{ d: true }] }));
  assert.notDeepEqual(shapeOf(base), shapeOf({ a: "1", b: "x", c: [{ d: true }] }));
  assert.equal(sanitize({ userToken: "wm_secret" }).userToken, "<redacted>");
});
