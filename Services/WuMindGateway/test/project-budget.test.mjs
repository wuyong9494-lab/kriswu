import test from "node:test";
import assert from "node:assert/strict";
import { DatabaseSync } from "node:sqlite";
import { ensureSchemaUpgraded } from "../src/schema-upgrade.js";
import { pruneExpiredOperationalRows } from "../src/observability.js";
import worker from "../src/index.js";
import { makeEnv, mediaFixture, schemaSql } from "./media-fixture.mjs";

const projectID = "1a2b3c4d-0000-4000-8000-111111111111";
async function budgetFixture(t, exempt = false) {
  const fixture = await mediaFixture(t, exempt);
  const { env, userToken } = fixture;
  const background = [];
  t.after(async () => { await Promise.all(background); });
  const run = (path, { method = "GET", key, body, cap = 0, prior = 0, token = userToken, project = projectID } = {}) => {
    const headers = { Authorization: "Bearer " + token, "Content-Type": "application/json", "X-WuMind-Project-ID": project };
    if (method === "POST") {
      headers["X-WuMind-Project-Cap-Micros"] = String(cap);
      headers["X-WuMind-Project-Prior-Micros"] = String(prior);
      if (key) headers["Idempotency-Key"] = key;
    }
    return worker.fetch(new Request("https://gw.test/v1/" + path, {
      method, headers, body: JSON.stringify(body),
    }), env, { waitUntil(promise) { background.push(promise); } });
  };
  const submit = (path, key, body, options) => run("budgeted/" + path, { method: "POST", key, body, ...options });
  const speech = (key, options) => submit("audio/speech", key, { input: "朗读" }, options);
  const state = async options => (await run("project-budget", options)).json();
  const update = body => run("project-budget", { method: "PUT", body });
  return { ...fixture, run, submit, speech, state, update };
}

async function expectError(response, code, status = 409) {
  const data = await response.json();
  assert.equal(response.status, status, JSON.stringify(data));
  assert.equal(data.code, code);
}

test("project CAS, first-bind migration, concurrent last-cent reservations and cross-account isolation", async t => {
  const { run, speech, submit, state, update, register, sqlite, userID } = await budgetFixture(t);
  const upstream = t.mock.method(globalThis, "fetch", async () => new Response("ID3"));
  assert.equal((await run("project-budget", { token: "bad-token" })).status, 401);
  const empty = { version: 1, projectID, capMicros: null, spentMicros: 0, reservedMicros: 0, revision: 0 };
  assert.deepEqual(await state(), empty);
  const options = { cap: 50000, prior: 30000, project: projectID.toUpperCase() };
  const keys = ["take-one", "take-two"];
  const results = await Promise.all(keys.map(key => speech(key, options)));
  const successful = results.findIndex(res => res.status === 200);
  assert.ok(successful >= 0);
  await expectError(results[1 - successful], "project_budget_exceeded");
  assert.equal(upstream.mock.callCount(), 1);
  assert.deepEqual(await state(), { ...empty, capMicros: 50000, spentMicros: 50000, revision: 1 });
  const other = await register();
  assert.deepEqual(await state({ token: other.userToken }), empty);
  const replay = await speech(keys[successful], options);
  assert.equal(replay.headers.get("X-WuMind-Cost-Yuan"), "0");
  await expectError(await submit("audio/speech", keys[successful], { input: "修改" }, options), "project_request_conflict");
  await expectError(await speech(keys[successful], { ...options, project: projectID.replace("1a", "2a") }), "project_request_conflict");
  await expectError(await speech("stale"), "project_budget_changed");
  const revision = 1;
  const changes = await Promise.all([80000, 90000].map(capMicros => update({ revision, capMicros })));
  assert.equal(changes.filter(r => r.ok).length, 1);
  await expectError(changes.find(r => !r.ok), "project_budget_changed");
  await expectError(await speech("stale", options), "project_budget_changed");
  const lifted = await update({ capMicros: null, revision: 2, priorMicros: 0 });
  assert.deepEqual(await lifted.json(), { ...empty, revision: 3, spentMicros: 50000 });
  assert.equal((await speech("new")).status, 200);
  assert.equal((await state()).spentMicros, 70000);
  assert.equal(sqlite.prepare("SELECT total_spent_micros FROM users WHERE id=?").get(userID).total_spent_micros, 40000);
  assert.equal(upstream.mock.callCount(), 2);
});

test("invalid budget, unpriced routes and insufficient project credit fail before dispatch", async t => {
  const { submit, speech, update, sqlite } = await budgetFixture(t);
  const upstream = t.mock.method(globalThis, "fetch", async () => Response.json({}));
  await expectError(await update({ revision: 0 }), "project_budget_invalid", 400);
  await expectError(await speech("", { cap: 10000 }), "project_budget_invalid", 400);
  for (const options of [{ cap: -1 }, { cap: 1.1 }, { prior: 1e20 }, { project: "bad" }]) {
    await expectError(await speech("invalid", options), "project_budget_invalid", 400);
  }
  await expectError(await submit("account/redeem", "bad", {}), "project_budget_unsupported", 404);
  for (const [path, body] of [
    ["chat/completions", { model: "deepseek-chat", messages: [{ role: "user", content: "一句话" }] }],
    ["images/generations", { model: "gemini-3.1-flash-image-preview", prompt: "日出" }],
    ["videos", { model: "sora-2", prompt: "日出", seconds: "4", size: "1280x720" }],
    ["audio/speech", { input: "朗读" }], ["audio/transcriptions", { audioBase64: "AQID" }],
  ]) {
    await expectError(await submit(path, path.replace("/", "-"), body, { cap: 1 }), "project_budget_exceeded");
  }
  assert.equal(upstream.mock.callCount(), 0);
  assert.equal(sqlite.prepare("SELECT count(*) AS n FROM credit_reservations").get().n, 0);
});

test("unknown upstream outcome retains the key across expiration, definite rejection releases the hold", async t => {
  const { sqlite, speech, state } = await budgetFixture(t);
  let reject = true;
  const upstream = t.mock.method(globalThis, "fetch", async () => {
    if (reject) return new Response("invalid", { status: 400 });
    throw new Error("transport lost");
  });
  assert.equal((await speech("rejected")).ok, false);
  assert.equal((await state()).reservedMicros, 0);
  reject = false;
  await expectError(await speech("pending"), "project_request_pending");
  await expectError(await speech("pending"), "project_request_pending");
  assert.equal((await state()).reservedMicros, 20000);
  sqlite.exec("UPDATE credit_reservations SET expires_epoch=0");
  assert.equal((await state()).reservedMicros, 0);
  await expectError(await speech("pending"), "project_request_pending");
  assert.equal((await state()).spentMicros, 0);
  assert.equal(upstream.mock.callCount(), 2);
});

test("audio cache purge is owner-scoped, TTL is enforced and compact receipts survive normal cleanup", async t => {
  const { submit, state, run, register, sqlite, env, userID } = await budgetFixture(t);
  const upstream = t.mock.method(globalThis, "fetch", async () => Response.json({ text: "字幕" }));
  const transcribe = key => submit("audio/transcriptions", key, { audioBase64: "AQID" });
  const clear = async token => (await run("audio/cache", { method: "DELETE", token })).json();
  assert.equal((await transcribe("old")).status, 200);
  const other = await register();
  assert.equal((await clear(other.userToken)).cleared, 0);
  sqlite.exec("UPDATE credit_reservations SET settled_at=datetime('now','-2 hours')");
  await expectError(await transcribe("old"), "duplicate_settled");
  assert.equal(sqlite.prepare("SELECT response_json FROM credit_reservations").get().response_json, null);
  assert.equal((await transcribe("manual")).status, 200);
  assert.equal((await clear()).cleared, 1);
  await expectError(await transcribe("manual"), "duplicate_settled");
  assert.equal((await transcribe("scheduled")).status, 200);
  const future = Math.floor(Date.now() / 1000) + 40 * 86400;
  const { pruned } = await pruneExpiredOperationalRows(env, { nowEpoch: future });
  assert.equal(pruned.audioPayloads, 1);
  await expectError(await transcribe("scheduled"), "duplicate_settled");
  assert.equal((await state()).spentMicros, 180000);
  assert.equal(upstream.mock.callCount(), 3);
  assert.equal((await transcribe("delete-account")).status, 200);
  sqlite.prepare("DELETE FROM users WHERE id=?").run(userID);
  assert.equal(sqlite.prepare("SELECT count(*) AS n FROM credit_reservations WHERE response_json IS NOT NULL").get().n, 0);
  assert.equal(sqlite.prepare("SELECT count(*) AS n FROM project_budgets").get().n, 0);
});

test("a failed project video refunds a single original reservation after read-only recovery", async t => {
  const { run, submit, recover, state } = await budgetFixture(t);
  const upstream = t.mock.method(globalThis, "fetch", async (_, init) =>
    Response.json({ id: "provider-id", status: init.method === "POST" ? "queued" : "failed" })
  );
  const body = { model: "sora-2", prompt: "日出", seconds: "4", size: "1280x720" };
  const first = await (await submit("videos", "video", body)).json();
  assert.ok(first.id?.startsWith("VID-"), JSON.stringify(first));
  const reserved = (await state()).reservedMicros;
  assert.ok(reserved > 0);
  assert.equal((await (await recover("video")).json()).job.id, first.id);
  assert.equal((await (await submit("videos", "video", body)).json()).id, first.id);
  await expectError(await submit("videos", "video", { ...body, prompt: "不同" }), "project_request_conflict");
  assert.equal(upstream.mock.callCount(), 1);
  assert.equal((await state()).reservedMicros, reserved);
  const poll = await (await run("videos/" + first.id)).json();
  assert.equal(poll.status, "failed", JSON.stringify(poll));
  assert.equal((await state()).reservedMicros, 0);
  assert.equal((await state()).spentMicros, 0);
  assert.equal(upstream.mock.callCount(), 2);
});


test("old D1 schema upgrades in place without resetting a credit hold", async t => {
  const sqlite = new DatabaseSync(":memory:");
  t.after(() => sqlite.close());
  sqlite.exec(schemaSql);
  sqlite.exec("DROP TRIGGER purge_user_replays; DROP TABLE project_budgets; ALTER TABLE credit_reservations DROP COLUMN project_id; ALTER TABLE credit_reservations DROP COLUMN request_fingerprint;");
  sqlite.exec("INSERT INTO credit_reservations (id,user_id,reserved_micros,kind,expires_epoch) VALUES ('old','user',82000,'video',2000000000)");
  const env = makeEnv(sqlite);
  await Promise.all([ensureSchemaUpgraded(env), ensureSchemaUpgraded(env)]);
  const row = sqlite.prepare("SELECT * FROM credit_reservations WHERE id='old'").get();
  assert.equal(row.project_id, null);
  assert.equal(row.request_fingerprint, null);
  assert.equal(row.reserved_micros, 82000);
  assert.equal(row.status, "reserved");
  assert.equal(sqlite.prepare("SELECT count(*) AS n FROM project_budgets").get().n, 0);
  assert.ok(sqlite.prepare("SELECT 1 FROM sqlite_master WHERE type='index' AND name='idx_credit_project'").get());
});

test("budget and wallet rollback together on a D1 write failure", async t => {
  const { sqlite, speech, state } = await budgetFixture(t);
  const upstream = t.mock.method(globalThis, "fetch", async () => new Response("ID3"));
  sqlite.exec("CREATE TRIGGER wallet_fault BEFORE UPDATE OF reserved_micros ON users BEGIN SELECT RAISE(ABORT,'mock D1 write fault'); END");
  assert.equal((await speech("atomic", { prior: 1000 })).status, 500);
  assert.equal((await state()).revision, 0);
  assert.equal(sqlite.prepare("SELECT count(*) AS n FROM credit_reservations").get().n, 0);
  assert.equal(upstream.mock.callCount(), 0);
  sqlite.exec("DROP TRIGGER wallet_fault");
  assert.ok((await speech("atomic", { prior: 1000 })).ok);
  assert.equal((await state()).spentMicros, 21000);
});

for (const exempt of [false, true]) {
  test("chat and vision share project credit and replay without requiring more funds (exempt=" + exempt + ")", async t => {
    const { submit, state, sqlite, userID } = await budgetFixture(t, exempt);
    const upstream = t.mock.method(globalThis, "fetch", async () => new Response(
      'data: {"choices":[{"delta":{"content":"质检通过"}}],"usage":{"prompt_tokens":840,"completion_tokens":8}}\n\ndata: [DONE]\n\n',
      { headers: { "Content-Type": "text/event-stream" } }
    ));
    const message = { role: "user", content: "核对画面" };
    const vision = { model: "gpt-4o", messages: [{ ...message, images: [{ mimeType: "image/png", base64Data: "AQID" }] }] };
    const text = { model: "deepseek-chat", messages: [message] };
    const options = { cap: 500000 };
    const chat = (key, payload) => submit("chat/completions", key, payload, options);
    for (const [key, payload] of [["chat", text], ["vision", vision]]) {
      const res = await chat(key, payload);
      const output = await res.text();
      assert.equal(res.status, 200, output);
      assert.match(output, /质检通过/);
      assert.match(output, /wumind_billing/);
    }
    const ledger = sqlite.prepare("SELECT count(*) AS n, sum(cost_micros) AS spent FROM ledger WHERE reservation_id IS NOT NULL").get();
    assert.equal(ledger.n, 2);
    assert.equal(ledger.spent > 0, !exempt);
    assert.equal((await state()).spentMicros, ledger.spent);
    assert.equal((await state()).reservedMicros, 0);
    sqlite.prepare("UPDATE users SET balance_micros=0 WHERE id=?").run(userID);
    const replay = await chat("vision", { messages: vision.messages, model: vision.model });
    assert.match(await replay.text(), /质检通过/);
    await expectError(await chat("vision", text), "project_request_conflict");
    assert.equal(upstream.mock.callCount(), 2);
  });

  test("concurrent completion and synchronous terminal videos settle once (exempt=" + exempt + ")", async t => {
    const { run, submit, state, sqlite, userID } = await budgetFixture(t, exempt);
    let sync = false;
    const upstream = t.mock.method(globalThis, "fetch", async (_, init) => Response.json({
      id: sync ? "upstream-fast" : "upstream-slow", status: sync || init.method !== "POST" ? "completed" : "queued",
    }));
    const body = { model: "sora-2", prompt: "日出", seconds: "4", size: "1280x720" };
    const first = await (await submit("videos", "async", body)).json();
    assert.ok(first.id);
    const poll = async () => (await run("videos/" + first.id)).json();
    const results = await Promise.all([poll(), poll()]);
    for (const res of results) assert.equal(res.status, "completed", JSON.stringify(res));
    await poll();
    sync = true;
    const second = await (await submit("videos", "sync", body)).json();
    assert.equal(second.status, "completed", JSON.stringify(second));
    const prior = upstream.mock.callCount();
    await run("videos/" + second.id);
    assert.equal(upstream.mock.callCount(), prior);
    const ledger = sqlite.prepare("SELECT count(*) AS n, sum(cost_micros) AS spent FROM ledger WHERE reservation_id IS NOT NULL").get();
    assert.equal(ledger.n, 2);
    assert.equal(ledger.spent > 0, !exempt);
    assert.equal((await state()).spentMicros, ledger.spent);
    assert.equal((await state()).reservedMicros, 0);
    assert.equal(sqlite.prepare("SELECT total_spent_micros FROM users WHERE id=?").get(userID).total_spent_micros, ledger.spent);
  });
}

test("project stream aborted before first token reports pending and closes the writer", { timeout: 5000 }, async t => {
  const { submit, state } = await budgetFixture(t);
  const upstream = t.mock.method(globalThis, "fetch", async () => new Response(new ReadableStream({
    start(controller) { controller.error(new Error("stream aborted")); },
  })));
  const chat = () => submit("chat/completions", "empty", { model: "deepseek-chat", messages: [{ role: "user", content: "开场" }] });
  const output = await (await chat()).text();
  assert.match(output, /project_request_pending/);
  assert.match(output, /DONE/);
  await expectError(await chat(), "project_request_pending");
  assert.ok((await state()).reservedMicros > 0);
  assert.equal(upstream.mock.callCount(), 1);
});

test("image generation and edits share credit, and a lost Kling extension receipt cannot launch a second job", async t => {
  const { submit, state, sqlite, env, userID } = await budgetFixture(t);
  const png = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==";
  const upstream = t.mock.method(globalThis, "fetch", async url => {
    if (!String(url).includes("generateContent")) throw new Error("connection lost after sending");
    return Response.json({ candidates: [{ content: { parts: [{ inlineData: { mimeType: "image/png", data: png } }] } }] });
  });
  const image = { model: "gemini-3.1-flash-image-preview", prompt: "日出" };
  assert.equal((await submit("images/generations", "generate", image)).status, 200);
  const before = (await state()).spentMicros;
  assert.ok(before > 0);
  const edit = await submit("images/edits", "edit", { ...image, referenceImage: { mimeType: "image/png", base64Data: png } });
  assert.equal(edit.status, 200, await edit.text());
  assert.ok((await state()).spentMicros > before);
  env.KLING_API_KEY = crypto.randomUUID();
  sqlite.prepare("INSERT INTO video_jobs (id,user_id,upstream_job_id,upstream_route,model_id,reservation_id,seconds) VALUES ('VID-source',?,'source','kling_official','kling-v3-omni','original',8)").run(userID);
  for (const path of ["extend", "lip-sync"]) {
    const send = () => submit("videos/" + path, path, { sourceJobID: "VID-source", text: "你好", seconds: 5 });
    await expectError(await send(), "project_request_pending");
    await expectError(await send(), "project_request_pending");
  }
  assert.equal(upstream.mock.callCount(), 4);
});

test("a protocol hint in a 5xx image response must never trigger a second paid request", async t => {
  const { submit, state } = await budgetFixture(t);
  const upstream = t.mock.method(globalThis, "fetch", async () => new Response("protocol_not_supported /ai/v1/images", { status: 502 }));
  const image = () => submit("images/generations", "single", { model: "gemini-3.1-flash-image-preview", prompt: "日出" });
  await expectError(await image(), "project_request_pending");
  await expectError(await image(), "project_request_pending");
  assert.ok((await state()).reservedMicros > 0);
  assert.equal(upstream.mock.callCount(), 1);
});

test("explicit video and image rejections refund the hold without altering approved input and retrying", async t => {
  const { submit, state, sqlite, userID } = await budgetFixture(t);
  const upstream = t.mock.method(globalThis, "fetch", async () => new Response("unsupported duration; protocol_not_supported /ai/v1/images", { status: 422 }));
  const video = await submit("videos", "refused-video", { model: "sora-2", prompt: "日出", seconds: "8", size: "1280x720" });
  assert.equal(video.status, 422, await video.text());
  const image = await submit("images/generations", "refused-image", { model: "gemini-3.1-flash-image-preview", prompt: "日出" });
  assert.ok(!image.ok);
  assert.equal(upstream.mock.callCount(), 2);
  assert.equal((await state()).reservedMicros, 0);
  assert.equal((await state()).spentMicros, 0);
  assert.equal(sqlite.prepare("SELECT reserved_micros FROM users WHERE id=?").get(userID).reserved_micros, 0);
  assert.equal(sqlite.prepare("SELECT count(*) AS n FROM credit_reservations WHERE status='released'").get().n, 2);
});

test("late video success after expiration cannot charge again or consume a newer hold", async t => {
  const { submit, recover, run, sqlite, state } = await budgetFixture(t);
  const upstream = t.mock.method(globalThis, "fetch", async (_, init) => Response.json({
    id: "provider-late", status: init.method === "POST" ? "queued" : "completed",
  }));
  const body = { model: "sora-2", prompt: "日出", seconds: "4", size: "1280x720" };
  const job = await (await submit("videos", "late", body)).json();
  assert.ok(job.id);
  sqlite.exec("UPDATE credit_reservations SET expires_epoch=0");
  assert.equal((await state()).reservedMicros, 0);
  assert.equal((await (await recover("late")).json()).job.id, job.id);
  await expectError(await submit("videos", "late", body), "project_request_pending");
  const next = await (await submit("videos", "next", body)).json();
  assert.ok(next.id);
  const held = await state();
  assert.ok(held.reservedMicros > 0);
  const poll = await (await run("videos/" + job.id)).json();
  assert.equal(poll.status, "completed");
  assert.equal(poll.billing.costYuan, 0);
  assert.deepEqual(await state(), held);
  assert.equal(upstream.mock.callCount(), 3);
});

test("same project key racing for the exact remainder reaches the provider only once", async t => {
  const { speech, state } = await budgetFixture(t);
  const upstream = t.mock.method(globalThis, "fetch", async () => new Response("ID3"));
  const calls = await Promise.all([speech("same", { cap: 20000 }), speech("same", { cap: 20000 })]);
  assert.ok(calls.some(r => r.ok));
  for (const response of calls.filter(r => !r.ok)) await expectError(response, "idempotency_in_progress");
  assert.equal((await state()).spentMicros, 20000);
  assert.equal((await state()).reservedMicros, 0);
  assert.equal(upstream.mock.callCount(), 1);
});
