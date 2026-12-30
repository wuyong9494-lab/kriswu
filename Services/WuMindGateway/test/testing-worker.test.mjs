import { test } from "node:test";
import assert from "node:assert/strict";
import { createHash, createPublicKey, generateKeyPairSync, verify } from "node:crypto";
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

function wxFixture(t) {
  const { sqlite, env } = fixture(t);
  const { privateKey, publicKey } = generateKeyPairSync("ec", { namedCurve: "prime256v1" });
  env.DUTY_HOURS_SIGNING_KEY_V1 = privateKey.export({ type: "pkcs8", format: "der" }).toString("base64");
  env.DUTY_HOURS_ADMIN_IDS = "WM-000001";
  const sha = value => createHash("sha256").update(value).digest("hex");
  const token = crypto.randomUUID();
  sqlite.prepare("INSERT INTO users(id,token_hash,registered_role) VALUES(?,?,?)")
    .run("WM-000001", sha(token), "user");
  const input = { action: "status", id: "a".repeat(32), digest: sha('{"页面":1}') };
  const send = (body = JSON.stringify(input), headers = {}, method = "POST") => worker.fetch(
    new Request(origin + "/v1/hours/wx-grant", {
      method, headers: { authorization: "Bearer " + token, "Content-Type": "application/json", ...headers },
      ...(method === "GET" ? {} : { body, duplex: "half" }),
    }), env);
  return { sqlite, env, publicKey, input, send, sha };
}

test("enrolled hours grants verify against the public SPKI and bind each action to the exact body digest", async t => {
  const { env, publicKey, input, send, sha } = wxFixture(t);
  const issuer = await worker.fetch(new Request(origin + "/v1/hours/wx-issuer"),
    { DUTY_HOURS_SIGNING_KEY_V1: env.DUTY_HOURS_SIGNING_KEY_V1 });
  assert.equal(issuer.status, 200);
  assert.match(issuer.headers.get("Cache-Control"), /no-store/);
  const published = await issuer.json();
  assert.deepEqual(published, { publicKey: publicKey.export({ type: "spki", format: "der" }).toString("base64") });
  const verifier = { key: createPublicKey({ key: Buffer.from(published.publicKey, "base64"), type: "spki", format: "der" }),
    dsaEncoding: "ieee-p1363" };
  for (const action of ["create", "enhance", "status", "extend", "return", "close", "delete"]) {
    const start = Math.floor(Date.now() / 1000);
    const response = await send(JSON.stringify({ ...input, action }));
    assert.equal(response.status, 200);
    assert.match(response.headers.get("Cache-Control"), /no-store/);
    const result = await response.json();
    assert.deepEqual(Object.keys(result), ["grant"]);
    assert.match(result.grant, /^[\w-]+\.[\w-]{86}$/);
    const [segment, tag] = result.grant.split(".");
    const signature = Buffer.from(tag, "base64url");
    assert.equal(signature.length, 64);
    const bytes = Buffer.from(segment, "base64url");
    assert.ok(verify("sha256", Buffer.from(segment, "ascii"), verifier, signature));
    assert.equal(verify("sha256", bytes, verifier, signature), false);
    const claims = JSON.parse(bytes.toString("utf8"));
    assert.ok(Number.isInteger(claims.iat) && claims.iat >= start && claims.iat <= Math.floor(Date.now() / 1000));
    assert.deepEqual(claims, {
      v: 1, aud: "hours-wx-collect", owner: sha("hours-wx-collect:WM-000001"),
      action, id: input.id, digest: input.digest, iat: claims.iat, exp: claims.iat + 90,
    });
    const changed = Buffer.from(JSON.stringify({ ...claims, digest: sha('{ "页面":1}') })).toString("base64url");
    assert.equal(verify("sha256", Buffer.from(changed), verifier, signature), false);
  }
});

test("hours grants require a signed-in enrolled internal account", async t => {
  const { sqlite, env, input, send, sha } = wxFixture(t);
  const body = JSON.stringify(input);
  assert.equal((await send(body, { authorization: "" })).status, 401);
  assert.equal((await send(body, { authorization: "Bearer expired" })).status, 401);
  assert.equal((await send(body, { Origin: "https://example.invalid" })).status, 403);
  const external = "wm_ext_" + crypto.randomUUID();
  sqlite.prepare("INSERT INTO app_users(id,wumind_user_id,session_token_hash) VALUES(?,?,?)")
    .run("guest", "WM-000001", sha(external));
  assert.equal((await send(body, { authorization: "Bearer " + external })).status, 403);
  sqlite.prepare("UPDATE users SET registered_role='externalUser'").run();
  assert.equal((await send()).status, 403);
  sqlite.prepare("UPDATE users SET registered_role='admin'").run();
  env.DUTY_HOURS_ADMIN_IDS = "WM-000002";
  assert.equal((await send()).status, 403);
  env.DUTY_HOURS_ADMIN_IDS = "";
  assert.equal((await send()).status, 503);
  delete env.DUTY_HOURS_ADMIN_IDS;
  env.DUTY_HOURS_AUTH_MODE = "gateway-admin-v1";
  env.ADMIN_SECRET = crypto.randomUUID();
  assert.equal((await send()).status, 403);
  assert.equal((await send(body, {}, "GET")).status, 405);
  assert.equal((await worker.fetch(new Request(origin + "/v1/hours/wx-issuer", { method: "POST" }), env)).status, 405);
});

test("the extra Testing organizer gets independent grants only alongside a valid primary roster", async t => {
  const { sqlite, env, send, sha } = wxFixture(t);
  const token = crypto.randomUUID();
  sqlite.prepare("INSERT INTO users(id,token_hash,registered_role) VALUES(?,?,?)")
    .run("WM-000002", sha(token), "user");
  const extra = () => send(undefined, { authorization: "Bearer " + token });
  const owner = async response => {
    assert.equal(response.status, 200);
    const { grant } = await response.json();
    return JSON.parse(Buffer.from(grant.split(".")[0], "base64url")).owner;
  };
  for (const value of ["", "*", "wm-000002", "WM-000002,WM-000003", "WM-000003", ["WM-000002"]]) {
    env.DUTY_HOURS_EXTRA_ORGANIZER = value;
    assert.equal((await extra()).status, 403);
    assert.equal((await send()).status, 200);
  }
  env.DUTY_HOURS_EXTRA_ORGANIZER = "WM-000002";
  assert.equal(await owner(await send()), sha("hours-wx-collect:WM-000001"));
  assert.equal(await owner(await extra()), sha("hours-wx-collect:WM-000002"));
  sqlite.prepare("UPDATE users SET registered_role='externalUser' WHERE id='WM-000002'").run();
  assert.equal((await extra()).status, 403);
  env.DUTY_HOURS_AUTH_MODE = "gateway-admin-v1";
  env.ADMIN_SECRET = crypto.randomUUID();
  env.DUTY_HOURS_ADMIN_IDS = "*";
  for (const missing of [false, true]) {
    if (missing) delete env.DUTY_HOURS_ADMIN_IDS;
    assert.deepEqual(await (await call(env, "/v1/hours/ready")).json(), { organizerPolicy: "unavailable" });
    assert.equal((await send()).status, 503);
    assert.equal((await extra()).status, 503);
  }
});

test("hours grant validation bounds streamed bytes, validates fields and fails closed on signing errors", async t => {
  const { env, input, send } = wxFixture(t);
  const json = JSON.stringify(input);
  assert.equal((await send(json.padEnd(512))).status, 200);
  assert.equal((await send(json.padEnd(513))).status, 413);
  assert.equal((await send(json, { "Content-Length": "513" })).status, 413);
  assert.equal((await send(json, { "Content-Type": "text/plain" })).status, 400);
  assert.equal((await send("[")).status, 400);
  assert.equal((await send(Uint8Array.of(0xff))).status, 400);
  let chunks = 0, cancelled = false;
  const stream = new ReadableStream({
    pull(controller) { chunks++; controller.enqueue(new Uint8Array(256)); },
    cancel() { cancelled = true; },
  }, { highWaterMark: 0 });
  assert.equal((await send(stream, { "Content-Length": "1" })).status, 413);
  assert.ok(cancelled);
  assert.equal(chunks, 3);
  const readSizes = [];
  const bytes = new ReadableStream({
    type: "bytes",
    pull(controller) {
      const request = controller.byobRequest;
      readSizes.push(request.view.byteLength);
      request.respond(request.view.byteLength);
    },
  });
  assert.equal((await send(bytes)).status, 413);
  assert.deepEqual(readSizes, [512, 1]);
  for (const invalid of [null, [], {}, { ...input, id: ["a".repeat(32)] }, { ...input, digest: "A".repeat(64) },
    { ...input, id: "a".repeat(31) }, { ...input, action: "access" }, { ...input, owner: "forged" }]) {
    assert.equal((await send(JSON.stringify(invalid))).status, 400);
  }
  for (const invalid of [undefined, "not-base64!", Buffer.from("not pkcs8").toString("base64"),
    generateKeyPairSync("ec", { namedCurve: "secp384r1" }).privateKey.export({ type: "pkcs8", format: "der" }).toString("base64")]) {
    env.DUTY_HOURS_SIGNING_KEY_V1 = invalid;
    const issuer = await call(env, "/v1/hours/wx-issuer");
    const grant = await send();
    assert.equal(issuer.status, 503);
    assert.equal(grant.status, 503);
    assert.deepEqual(Object.keys(await issuer.json()), ["error"]);
    assert.deepEqual(Object.keys(await grant.json()), ["error"]);
  }
});

test("Testing rejects a foreign origin before accessing any bindings, and rejects missing DB", async () => {
  for (const url of [origin + ".invalid", origin.replace("https:", "http:"), "https://unrelated.example"]) {
    const denied = await worker.fetch(new Request(url + "/v1/health"), {
      get DB() { throw new Error("unexpected database access"); },
    });
    assert.equal(denied.status, 421);
  }
  assert.equal((await call({}, "/v1/health")).status, 503);
});

test("hours cover is a cacheable static PNG with no DB access and no foreign origins", async () => {
  const env = { get DB() { throw new Error("unexpected database access"); } };
  const path = "/hours/cover-v2.png";
  const old = await call(env, "/hours/cover-v1.png");
  assert.equal(old.status, 200);
  const previous = Buffer.from(await old.arrayBuffer());
  assert.equal(previous.readUInt32BE(16), 320);
  const { readFileSync } = await import("node:fs");
  for (const method of ["GET","HEAD"]) {
    const foreign = await worker.fetch(new Request("https://example.invalid" + path, {method}), env);
    assert.equal(foreign.status,421);
    const response = await worker.fetch(new Request(origin + path,{method}), env);
    assert.equal(response.status,200);
    assert.equal(response.headers.get("content-type"),"image/png");
    assert.equal(response.headers.get("x-content-type-options"),"nosniff");
    assert.match(response.headers.get("cache-control"),/public, max-age=[1-9]/);
    const bytes = Buffer.from(await response.arrayBuffer());
    if (method === "HEAD") assert.equal(bytes.length,0);
    else {
      assert.equal(bytes.subarray(0,8).toString("hex"),"89504e470d0a1a0a");
      assert.equal(bytes.readUInt32BE(16),320);
      assert.equal(bytes.readUInt32BE(20),320);
      assert.deepEqual(bytes, readFileSync(new URL("../../../App/DutyHoursMark.png", import.meta.url)));
      assert.notDeepEqual(bytes, previous);
    }
  }
  assert.equal((await worker.fetch(new Request(origin + path,{method:"POST"}),env)).status,405);
});

test("hours previews are generic and ignore forwarding headers, task IDs and query strings", async () => {
  const env = { DB: { prepare() { throw new Error("unexpected database query"); } } };
  const id = "d".repeat(32);
  const headers = { "X-Forwarded-Host":"example.invalid", "X-Forwarded-Proto":"http" };
  for (const method of ["GET","HEAD"]) {
    const url = origin + "/hours/" + id + (method === "GET" ? "/" : "") + "?from=sample-query";
    const response = await worker.fetch(new Request(url,{method,headers}),env);
    assert.equal(response.status,200);
    assert.match(response.headers.get("content-type"),/text\/html/);
    assert.equal(response.headers.get("referrer-policy"),"no-referrer");
    assert.match(response.headers.get("cache-control"),/no-store/);
    const html = await response.text();
    if (method === "HEAD") assert.equal(html,"");
    else {
      assert.ok(html.includes('property="og:image" content="' + origin + '/hours/cover-v2.png"'));
      assert.ok(!html.includes(id));
      assert.doesNotMatch(html,/example\.invalid|sample-query|og:url|rel="canonical"/);
    }
  }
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
  sqlite.prepare("INSERT INTO users(id,token_hash) VALUES(?,?)").run("WM-000001", Buffer.from(hash).toString("hex"));
  const proof = "a".repeat(64);
  const invite = {id,deadline: Math.floor(Date.now()/1000)+600,months:[{key:"2026-09",days:22}],
    members:[{ref:"b".repeat(32),proof,box:Buffer.alloc(36).toString("base64"),count:1}]};
  assert.equal((await api("create",invite,null)).status,401);
  assert.equal((await api("create",invite,token)).status,503);
  const ready = async () => (await call(env,"/v1/hours/ready")).json();
  assert.deepEqual(await ready(),{organizerPolicy:"unavailable"});
  for (const invalid of ["","*","WM-000001,*","wm-000001","WM-000001,"]) {
    env.DUTY_HOURS_ADMIN_IDS = invalid;
    assert.equal((await api("access",{},token)).status,503);
  }
  env.DUTY_HOURS_ADMIN_IDS = "WM-000002";
  sqlite.prepare("UPDATE users SET registered_role='admin' WHERE id=?").run("WM-000001");
  for (const action of ["access","create","enhance","status","close","return","delete","extend"]) {
    assert.equal((await api(action,{...invite,role:"admin"},token)).status,403);
  }
  env.DUTY_HOURS_ADMIN_IDS = "WM-000001, WM-000002";
  assert.deepEqual(await ready(),{organizerPolicy:"enrolled-v1"});
  sqlite.prepare("UPDATE users SET registered_role='externalUser' WHERE id=?").run("WM-000001");
  assert.equal((await api("access",{},token)).status,403);
  sqlite.prepare("UPDATE users SET registered_role='user' WHERE id=?").run("WM-000001");
  assert.deepEqual(await (await api("access",{},token)).json(),{organizer:true});
  assert.equal((await api("create",invite,token)).status,200);
  delete env.DUTY_HOURS_ADMIN_IDS; // Pausing collection management must not break employee links.
  const employee = {id,proof,device:"1".repeat(32)};
  assert.equal((await api("form",employee)).status,200);
  assert.equal((await api("submit",{...employee,values:[[22]],version:0,confirm:false})).status,200);
  assert.equal((await api("status",{id})).status,401);
  assert.equal((await api("status",{id},token)).status,503);
  env.DUTY_HOURS_ADMIN_IDS = "WM-000001,WM-000002";
  const second = crypto.randomUUID();
  const secondHash = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(second));
  sqlite.prepare("INSERT INTO users(id,token_hash) VALUES(?,?)").run("WM-000002", Buffer.from(secondHash).toString("hex"));
  assert.equal((await api("status",{id},second)).status,404);
  env.DUTY_HOURS_ADMIN_IDS = "WM-000001";
  env.DUTY_HOURS_EXTRA_ORGANIZER = "WM-000002";
  assert.equal((await api("access",{},second)).status,200);
  assert.equal((await api("status",{id},second)).status,404);
  const nextID = "e".repeat(32);
  assert.equal((await api("create",{...invite,id:nextID},second)).status,200);
  assert.equal((await api("status",{id:nextID},token)).status,404);
  delete env.DUTY_HOURS_EXTRA_ORGANIZER;
  assert.equal((await api("access",{},second)).status,403);
  const summary = await (await api("status",{id},token)).json();
  assert.deepEqual(summary.members[0].values,[[22]]);
  assert.equal(sqlite.prepare("SELECT COUNT(*) AS n FROM ledger").get().n,0);
});

test("Testing requires explicit administrator mode, a live internal identity and an exact signed hours request", async t => {
  const {createHash,createHmac,randomBytes}=await import("node:crypto");
  const {sqlite,env}=fixture(t);
  const key=randomBytes(32).toString("hex");
  env.ADMIN_SECRET=key;
  const sha=data=>createHash("sha256").update(data).digest("hex");
  const enroll=slot=>{
    const session=crypto.randomUUID();
    sqlite.prepare("INSERT INTO users(id,token_hash,registered_role) VALUES(?,?,?)")
      .run("WM-00000"+slot,sha(session),slot===3?"externalUser":"admin");
    return "Bearer "+session;
  };
  const first=enroll(1), second=enroll(2), external=enroll(3);
  const base=origin+"/v1/hours/";
  const now=Math.floor(Date.now()/1000);
  const sign=(action="access",body="{}",user=first,stamp=now)=>{
    const input=["wumind-hours-v1",stamp,"POST",base+action,sha(user),sha(body)].join("\n");
    return stamp+"."+createHmac("sha256",key).update(input).digest("hex");
  };
  const send=(action="access",body="{}",user=first,proof=sign(action,body,user),extra={})=>{
    const headers={"Content-Type":"application/json","Authorization":user,"X-WuMind-Hours-Proof":proof,...extra};
    return worker.fetch(new Request(base+action,{method:"POST",headers,body}),env);
  };
  const ready=async()=> (await (await call(env,"/v1/hours/ready")).json()).organizerPolicy;
  assert.equal(await ready(),"unavailable");
  assert.equal((await send()).status,503);
  env.DUTY_HOURS_AUTH_MODE="gateway-admin-v1";
  assert.equal(await ready(),"gateway-admin-v1");
  assert.equal((await send("access","{}","")).status,401);
  assert.equal((await send("access","{}",first,"",{"X-WuMind-Admin-Secret":key})).status,403);
  assert.equal((await send("access","{}",first,sign("access","{}",first,now-120))).status,403);
  assert.equal((await send("access","{}",first,sign("access","{}",first,now+120))).status,403);
  assert.equal((await send("access","{}",second,sign())).status,403);
  assert.equal((await send("access","{}",external)).status,403);
  assert.equal((await send("status","{}",first,sign())).status,403);
  assert.equal((await send("access",'{"role":"admin"}',first,sign())).status,403);
  assert.equal((await send("access","{}",first,sign(),{Origin:"https://example.invalid"})).status,403);
  assert.equal((await send("access","a".repeat(65537))).status,403);
  assert.deepEqual(await (await send()).json(),{organizer:true});
  assert.equal((await send("wx-grant", JSON.stringify({
    action: "status", id: "a".repeat(32), digest: sha("{}"),
  }))).status, 403);
  const id="c".repeat(32);
  const invite={id,deadline:now+3600,months:[{key:"2026-09",days:22}],
    members:[{ref:"b".repeat(32),proof:"a".repeat(64),box:Buffer.alloc(36).toString("base64"),count:1}]};
  assert.equal((await send("create",JSON.stringify(invite))).status,200);
  const status=JSON.stringify({id});
  assert.equal((await send("status",status)).status,200);
  assert.equal((await send("status",status,second)).status,404);
  assert.equal((await send("delete",status,first,sign("status",status))).status,403);
  env.DUTY_HOURS_ADMIN_IDS="WM-000002";
  assert.equal(await ready(),"enrolled-v1");
  assert.equal((await send()).status,403);
  env.DUTY_HOURS_ADMIN_IDS="";
  assert.equal(await ready(),"unavailable");
  assert.equal((await send()).status,503);
  delete env.DUTY_HOURS_ADMIN_IDS;
  env.ADMIN_SECRET=crypto.randomUUID();
  assert.equal((await send()).status,403);
  delete env.ADMIN_SECRET;
  assert.equal(await ready(),"unavailable");
  assert.equal((await send()).status,503);
  assert.equal(sqlite.prepare("SELECT COUNT(*) AS n FROM ledger").get().n,0);
});
