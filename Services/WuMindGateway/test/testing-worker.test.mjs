import { test } from "node:test";
import assert from "node:assert/strict";
import { DatabaseSync } from "node:sqlite";
import { pathToFileURL } from "node:url";
import { schemaSql, makeEnv } from "./media-fixture.mjs";

const { default: worker } = await import(process.env.TEST_WORKER_BUNDLE
  ? pathToFileURL(process.env.TEST_WORKER_BUNDLE).href : "../src/testing.js");
const origin = "https://wumind-bulling-gateway-test.wuyong9494.workers.dev";
const call = (env, path) => worker.fetch(new Request(origin + path), env);
function fixture(t) {
  const sqlite = new DatabaseSync(":memory:");
  t.after(() => sqlite.close());
  sqlite.exec(schemaSql);
  const { DB } = makeEnv(sqlite);
  return { sqlite, env: { DB, AUTO_CREDIT_PAUSED: "false", ALLOW_APPLE_PRODUCTION_IAP: "true" } };
}

test("Testing rejects a foreign origin before accessing any bindings, and rejects missing DB", async () => {
  for (const url of [origin + ".invalid", origin.replace("https:", "http:"), "https://unrelated.example"]) {
    const denied = await worker.fetch(new Request(url + "/v1/health"), {
      get DB() { throw new Error("unexpected database access"); },
    });
    assert.equal(denied.status, 421);
  }
  assert.equal((await call({}, "/v1/health")).status, 503);
});

test("Testing enforces nonproduction IAP and reports actual search readiness without upstream calls", async t => {
  const { env } = fixture(t);
  const health = await (await call(env, "/v1/health")).json();
  assert.equal(health.appleProductionIAPEnabled, false);
  assert.equal(health.projectBudgetVersion, 1);
  const config = await (await call(env, "/v1/public/config")).json();
  assert.equal(config.appleIAPProductionEnabled, false);
  assert.equal(config.searchConfigured, false);
  assert.equal(env.ALLOW_APPLE_PRODUCTION_IAP, "true");
  for (const key of ["BRAVE_SEARCH_API_KEY", "TAVILY_API_KEY", "SERPER_API_KEY"]) {
    const enabled = await (await call({ ...env, [key]: crypto.randomUUID() }, "/v1/public/config")).json();
    assert.equal(enabled.searchConfigured, true);
  }
});

test("Testing upgrades old budget columns once without losing balance or exceeding 50 queries", async t => {
  const { sqlite, env } = fixture(t);
  sqlite.exec(`
    DROP TRIGGER purge_user_replays;
    DROP TABLE project_budgets;
    ALTER TABLE credit_reservations DROP COLUMN project_id;
    ALTER TABLE credit_reservations DROP COLUMN request_fingerprint;
    INSERT INTO users(id,token_hash,balance_micros) VALUES ('fixture','offline',123400);
  `);
  const requests = [];
  const prepare = env.DB.prepare;
  env.DB.prepare = sql => {
    requests.push(sql);
    return prepare(sql);
  };
  const ready = await (await call(env, "/v1/health")).json();
  assert.equal(ready.projectBudgetVersion, 1);
  const info = requests.filter(q => q.startsWith("PRAGMA table_info("));
  assert.equal(new Set(info).size, info.length);
  t.diagnostic("Legacy database first health check statements: " + requests.length);
  assert.ok(requests.length < 50);
  assert.equal(sqlite.prepare("SELECT balance_micros FROM users WHERE id='fixture'").get().balance_micros, 123400);
  sqlite.prepare("SELECT project_id, request_fingerprint FROM credit_reservations").all();
  sqlite.prepare("SELECT project_id FROM project_budgets").all();
  requests.length = 0;
  assert.equal((await (await call(env, "/health")).json()).projectBudgetVersion, 1);
  assert.ok(!requests.some(q => /ALTER TABLE|PRAGMA table_info/.test(q)));
});

test("Testing never declares an uninitialized database budget-ready", async t => {
  const sqlite = new DatabaseSync(":memory:");
  t.after(() => sqlite.close());
  const { DB } = makeEnv(sqlite);
  const health = await (await call({ DB }, "/v1/health")).json();
  assert.equal(health.projectBudgetVersion, null);
});

test("Testing retries an interrupted upgrade without stamping an incomplete schema", async t => {
  const { sqlite, env } = fixture(t);
  sqlite.exec("DROP TRIGGER purge_user_replays; DROP TABLE project_budgets;");
  const prepare = env.DB.prepare;
  env.DB.prepare = sql => {
    if (/CREATE TABLE IF NOT EXISTS project_budgets/.test(sql)) throw new Error("interrupted");
    return prepare(sql);
  };
  const first = await (await call(env, "/v1/health")).json();
  assert.equal(first.projectBudgetVersion, null);
  assert.equal(sqlite.prepare("SELECT value FROM config WHERE key='schema_version'").get(), undefined);
  env.DB.prepare = prepare;
  const retried = await (await call(env, "/v1/health")).json();
  assert.equal(retried.projectBudgetVersion, 1);
  sqlite.prepare("SELECT project_id FROM project_budgets").all();
});

test("The test cron defaults to retention without running cloud tasks or requesting prices", async t => {
  const { env } = fixture(t);
  await call(env, "/v1/health");
  const prepare = env.DB.prepare;
  const statements = [];
  env.DB.prepare = sql => {
    statements.push(sql);
    return prepare(sql);
  };
  const work = [];
  await worker.scheduled({}, env, { waitUntil: promise => work.push(promise) });
  await Promise.all(work);
  assert.equal(work.length, 1);
  assert.ok(statements.some(sql => /UPDATE credit_reservations SET response_json=NULL/.test(sql)));
  assert.ok(!statements.some(sql => /FROM schedules|last_official_price_refresh_epoch/.test(sql)));
});

test("Only the test Worker handles hours, with owner auth and no billing calls", async t => {
  const { sqlite, env } = fixture(t);
  const id = "d".repeat(32);
  const path = "/hours/" + id;
  const page = await call(env, path);
  assert.equal(page.status, 200);
  assert.match(await page.text(), /工时填报/);
  assert.match(page.headers.get("cache-control"), /no-store/);
  const production = (await import("../src/index.js")).default;
  const normal = await production.fetch(new Request("https://example.invalid" + path),env,{});
  assert.notEqual(normal.status, 200);
  const api = (action, body, token) => worker.fetch(new Request(origin + "/v1/hours/" + action, {
    method: "POST", headers: { "Content-Type": "application/json", ...(token ? {authorization:"Bearer "+token}: {}) },
    body:JSON.stringify(body),
  }), env);
  const token = crypto.randomUUID();
  const hash = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(token));
  sqlite.prepare("INSERT INTO users(id,token_hash) VALUES(?,?)").run("organizer", Buffer.from(hash).toString("hex"));
  const proof = "a".repeat(64);
  const invite = {id,deadline: Math.floor(Date.now()/1000)+600,months:[{key:"2026-09",days:22}],
    members:[{ref:"b".repeat(32),proof,box:Buffer.alloc(36).toString("base64"),count:1}]};
  assert.equal((await api("create",invite,null)).status,401);
  assert.equal((await api("create",invite,token)).status,200);
  const employee = {id,proof,device:"1".repeat(32)};
  assert.equal((await api("form",employee)).status,200);
  assert.equal((await api("submit",{...employee,values:[[22]],version:0,confirm:false})).status,200);
  assert.equal((await api("status",{id})).status,401);
  const summary = await (await api("status",{id},token)).json();
  assert.deepEqual(summary.members[0].values,[[22]]);
  assert.equal(sqlite.prepare("SELECT COUNT(*) AS n FROM ledger").get().n,0);
});
