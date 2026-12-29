import { test } from "node:test";
import assert from "node:assert/strict";
import { DatabaseSync } from "node:sqlite";
import { makeEnv } from "./media-fixture.mjs";
import { handleDutyHours, pruneDutyHours } from "../src/duty-hours.js";

const random = () => crypto.randomUUID().replaceAll("-", "");
const now = () => Math.floor(Date.now() / 1000);
const months = [{ key: "2026-11", days: 21 }, { key: "2026-12", days: 23 }];
const row = (count = 2) => ({
  ref: random(), proof: random() + random(), box: btoa(random() + random()), count,
});
const origin = "https://test.invalid";
const values = [[0.29, 20], [20.71, 3]];

function fixture(t) {
  const sqlite = new DatabaseSync(":memory:");
  t.after(() => sqlite.close());
  const { DB } = makeEnv(sqlite);
  const owner = random(), id = random(), anonymous = null;
  const env = { DB };
  const data = { id, deadline: now() + 3600, months, members: [row(), row(1)] };
  const first = data.members[0];
  const auth = { id, proof: first.proof, device: random() };
  const submit = { ...auth, version: 0, confirm: false, values };
  async function send(path, body, status = 200, uid = ["form", "submit"].includes(path) ? anonymous : owner, headers = {}) {
    const res = await handleDutyHours(new Request(origin + "/v1/hours/" + path, {
      method: "POST", body: JSON.stringify(body),
      headers: { "Content-Type": "application/json; charset=utf-8", "CF-Connecting-IP": "192.0.2.7", ...headers },
    }), env, uid);
    assert.match(res.headers.get("Cache-Control"), /no-store/);
    const result = await res.json();
    if (status !== null) assert.equal(res.status, status, path + " " + (result.error || "unexpected success"));
    if (res.status !== 200) {
      assert.deepEqual(Object.keys(result), ["error"]);
      for (const s of [id, auth.proof, owner, data.members[0].box, auth.device]) assert.ok(!result.error.includes(s));
    }
    return status === null ? res.status : result;
  }
  return { sqlite, env, owner, id, data, first, auth, submit, send };
}

test("39 colleagues and 362 lines share one IP and one invitation without exposing the roster", async t => {
  const { send, data, id, sqlite } = fixture(t);
  // Synthetic worksheet dimensions only.
  data.members = Array.from({ length: 39 }, (_, i) => row(i < 11 ? 10 : 9));
  const initial = await send("create", data);
  assert.equal(initial.members.length, 39);
  assert.equal(initial.closed, false);
  assert.ok(initial.members.every(m => m.values === null && !m.returned && m.version === 0 && !m.submittedAt));
  assert.ok(!JSON.stringify(initial).includes(data.members[0].box));
  for (const m of data.members) {
    const credentials = { id, proof: m.proof, device: random() };
    const form = await send("form", credentials);
    assert.deepEqual(Object.keys(form).sort(), ["box", "deadline", "months", "returned", "submittedAt", "values", "version"]);
    assert.equal(form.box, m.box);
    assert.deepEqual(form.months, months);
    const lines = Array.from({ length: m.count }, (_, i) => i ? [0, 0] : [21, 23]);
    const receipt = await send("submit", { ...credentials, confirm: false, values: lines, version: 0 });
    assert.equal(receipt.version, 1);
    assert.deepEqual(receipt.values, lines);
    assert.ok(receipt.submittedAt > 0);
  }
  const report = await send("status", { id });
  assert.equal(report.members.filter(m => m.submittedAt > 0).length, 39);
  assert.equal(report.members.flatMap(m => m.values).length, 362);
  assert.equal(sqlite.prepare("SELECT COUNT(*) AS n FROM duty_hours_failures").get().n, 0);
});

test("creation retries tolerate reordered JSON and preserve submissions, but reject altered payload and foreign owners", async t => {
  const { send, id, data, first, auth, submit, sqlite } = fixture(t);
  await send("create", data);
  await send("submit", submit);
  const before = await send("status", { id });
  const retry = await send("create", {
    ...data, members: [...data.members].reverse(), months: months.map(({ key, days }) => ({ days, key })),
  });
  assert.deepEqual(retry, before);
  const stored = JSON.stringify(sqlite.prepare("SELECT * FROM duty_hours_members").all());
  assert.ok(!stored.includes(auth.device) && !stored.includes(auth.proof));
  await send("create", { ...data, members: [row()] }, 409);
  await send("create", { ...data, deadline: data.deadline + 1 }, 409);
  const other = random();
  for (const path of ["create", "status", "close", "return", "delete"]) {
    await send(path, data, 401, null);
    await send(path, path === "create" ? data : { id, ref: first.ref, version: 1 }, ["create", "return"].includes(path) ? 409 : 404, other);
  }
  assert.deepEqual(await send("status", { id }), before);
});

test("one concurrent submit wins, stale and wrong-browser writes fail; return keeps old rows and resets device", async t => {
  const { send, id, data, first, auth, submit } = fixture(t);
  await send("create", data);
  const race = await Promise.all([send("submit", submit, null), send("submit", submit, null)]);
  assert.deepEqual(race.sort(), [200, 409]);
  const other = { ...auth, device: random() };
  const changedBrowser = await send("form", other, 423);
  assert.match(changedBrowser.error,/首次提交时的微信或浏览器/);
  await send("submit", { ...submit, ...other, version: 1 }, 423);
  const restored = await send("form", auth);
  assert.equal(restored.version, 1);
  assert.deepEqual(restored.values, values);
  const edit = await send("submit", { ...submit, version: 1, values: [[1, 20], [20, 3]] });
  assert.equal(edit.version, 2);
  await send("return", { id, ref: first.ref }, 400);
  await send("return", { id, ref: first.ref, version: 1 }, 409);
  await send("form", other, 423);
  const back = await send("return", { id, ref: first.ref, version: 2 });
  const returned = back.members.find(m => m.ref === first.ref);
  assert.equal(returned.returned, true);
  assert.equal(returned.version, 3);
  assert.deepEqual(returned.values, edit.values);
  await send("return", { id, ref: first.ref, version: 3 }, 409);
  for (const identity of [auth, other]) {
    const blank = await send("form", identity);
    assert.equal(blank.values, null);
    assert.equal(blank.returned, true);
    assert.equal(blank.version, 3);
    assert.equal(blank.submittedAt, 0);
  }
  await send("submit", { ...submit, version: 2 }, 409);
  const corrected = await send("submit", { ...submit, ...other, version: 3 });
  assert.equal(corrected.returned, false);
  assert.equal(corrected.version, 4);
  await send("form", auth, 423);
});

test("server checks shape, precise hundredths, bounds, monthly totals and explicit confirmation", async t => {
  const { send, data, submit, auth } = fixture(t);
  await send("create", data);
  for (const invalid of [null, [], [[0, 0]], [[null, 20], [21, 3]], [["1", 20], [20, 3]],
    [[-0.01, 20], [21, 3]], [[11.333, 20], [0, 1]], [[10, 20], [21.01, 3]], [[0], [21, 3]]]) {
    await send("submit", { ...submit, values: invalid, confirm: true }, 400);
  }
  const exception = { ...submit, values: [[1.23, 1], [0, 0]] };
  await send("submit", exception, 422);
  assert.equal((await send("form", auth)).version, 0);
  assert.deepEqual((await send("submit", { ...exception, confirm: true })).values, exception.values);
});

test("closed tasks allow owner export only, deletion erases and cannot resurrect by replay", async t => {
  const { send, sqlite, id, data, auth, submit, first } = fixture(t);
  await send("create", data);
  await send("submit", submit);
  await send("close", { id });
  const closed = await send("close", { id });
  assert.equal(closed.closed, true);
  assert.equal(closed.members.find(m => m.ref === first.ref).version, 1);
  await send("submit", { ...submit, version: 1 }, 410);
  await send("form", auth, 410);
  await send("return", { id, ref: first.ref, version: 1 }, 409);
  assert.deepEqual(await send("delete", { id }), { ok: true });
  assert.equal(sqlite.prepare("SELECT COUNT(*) AS n FROM duty_hours_members").get().n, 0);
  await send("status", { id }, 404);
  await send("form", auth, 410);
  await send("create", data, 409);
});

test("expired tasks lock immediately and stop owner reads after 30 days even ahead of cleanup", async t => {
  const { send, env, sqlite, id, auth, data, submit } = fixture(t);
  await pruneDutyHours(env);
  await send("create", data);
  await send("submit", submit);
  const change = sqlite.prepare("UPDATE duty_hours_tasks SET deadline=?");
  change.run(now() - 1);
  assert.equal((await send("status", { id })).closed, false);
  await send("submit", submit, 410);
  await send("form", auth, 410);
  await pruneDutyHours(env);
  assert.equal((await send("status", { id })).members.length, 2);
  change.run(now() - 30 * 86400);
  await send("status", { id }, 404);
  await send("extend", { id, deadline: now() + 100 }, 409);
  await pruneDutyHours(env);
  for (const table of ["members", "tasks"]) assert.equal(sqlite.prepare("SELECT COUNT(*) AS n FROM duty_hours_" + table).get().n, 0);
});

test("owner can extend through retention, never shorten, reopen a manual close, or change the creation signature", async t => {
  const { send, sqlite, id, auth, data, submit } = fixture(t);
  await send("create", data);
  await send("submit", submit);
  const deadline = data.deadline + 3600;
  await send("extend", { id, deadline }, 401, null);
  await send("extend", { id, deadline }, 409, random());
  await send("extend", { id, deadline: now() + 180 * 86400 + 100 }, 400);
  await send("extend", { id, deadline: data.deadline - 10 }, 409);
  const extended = await send("extend", { id, deadline });
  assert.equal(extended.deadline, deadline);
  assert.deepEqual(await send("create", data), extended);
  const normalClock = t.mock.method(Date, "now", () => (data.deadline + 1) * 1000);
  assert.deepEqual(await send("create", data), extended);
  await send("create", { ...data, id: random() }, 400);
  normalClock.mock.restore();
  assert.equal((await send("form", auth)).deadline, deadline);
  await send("create", { ...data, deadline }, 409);
  sqlite.prepare("UPDATE duty_hours_tasks SET deadline=?").run(now() - 24 * 3600);
  await send("form", auth, 410);
  assert.deepEqual(await send("extend", { id, deadline }), extended);
  assert.deepEqual((await send("form", auth)).values, values);
  await send("close", { id });
  await send("extend", { id, deadline: deadline + 3600 }, 409);
  await send("form", auth, 410);
});

test("bad proofs are throttled without storing IP or blocking a different network", async t => {
  const { send, data, auth, sqlite, env } = fixture(t);
  const fixed = Date.now();
  t.mock.method(Date, "now", () => fixed);
  await send("create", data);
  for (let i = 0; i < 15; i++) await send("form", { ...auth, proof: random() + random() }, 403);
  await send("form", auth, 429);
  await send("form", auth, 200, null, { "CF-Connecting-IP": "192.0.2.9" });
  assert.ok(!JSON.stringify(sqlite.prepare("SELECT * FROM duty_hours_failures").all()).includes("192.0.2.7"));
  sqlite.exec("UPDATE duty_hours_failures SET expires=0");
  await pruneDutyHours(env);
  await send("form", auth);
});

test("invalid create, invalid browser origin, excessive body and internal errors fail safely", async t => {
  const { send, auth, data, first, env } = fixture(t);
  await send("form", auth, 410);
  for (const invalid of [{ members: [] }, { members: [first, first] }, { members: [{ ...first, box: "plain" }] },
    { members: [{ ...first, count: 0 }] }, { deadline: now() - 1 }, { months: [months[0], months[0]] },
    { months: [{ key: "2026-13", days: 20 }] }]) {
    await send("create", { ...data, ...invalid }, 400);
  }
  await send("form", auth, 403, null, { Origin: "https://other.invalid" });
  await send("form", auth, 415, null, { "Content-Type": "text/plain" });
  await send("form", { ...auth, extra: "x".repeat(65536) }, 413);
  env.DB.prepare = () => { throw new Error(auth.proof); };
  await send("create", data, 503);
});

function extension(data) {
  return { id: data.id, format: 2, catalogBox: row().box,
    members: data.members.map(({ ref }) => ({ ref, infoBox: row().box })) };
}

test("in-place upgrade preserves originals, earlier submissions and browser lock; repeated encryption never overwrites", async t => {
  const { sqlite, env, owner, id, send, data, auth, submit, first } = fixture(t);
  const before = await send("create", data);
  assert.equal(before.enhanced, false);
  const previous = await send("submit", submit);
  // Recreate the pre-upgrade D1 layout and a cold Worker binding.
  sqlite.exec("DROP TABLE duty_hours_info; DROP TABLE duty_hours_catalog");
  env.DB = makeEnv(sqlite).DB;
  const meta = extension(data);
  await send("enhance", meta, 401, null);
  await send("enhance", meta, 404, random());
  for (const members of [[], meta.members.slice(1), [meta.members[0], meta.members[0]],
    [meta.members[0], { ...meta.members[1], ref: random() }],
    [meta.members[0], { ...meta.members[1], infoBox: "invalid" }]]) {
    await send("enhance", { ...meta, members }, 400);
  }
  assert.equal((await send("status", { id })).enhanced, false);
  const report = await send("enhance", { ...meta, members: [...meta.members].reverse() });
  assert.equal(report.enhanced, true);
  assert.equal(report.members.find(m => m.ref === first.ref).version, 1);
  assert.ok(!JSON.stringify(report).includes(meta.catalogBox));
  assert.deepEqual(await send("enhance", extension(data)), report);
  assert.deepEqual(await send("create", { ...data, format: 2 }), report);
  const restored = await send("form", auth);
  assert.deepEqual(restored, { ...previous, catalogBox: meta.catalogBox, infoBox: meta.members[0].infoBox });
  await send("form", { ...auth, device: random() }, 423);
  const second = await send("form", { ...auth, proof: data.members[1].proof });
  assert.equal(second.infoBox, meta.members[1].infoBox);
  assert.ok(!JSON.stringify(second).includes(restored.infoBox));
  await send("status", { id, format: 2 }, 404, random());
  await send("delete", { id, format: 2 }, 404, random());
  await send("enhance", meta, 403, owner, { Origin: "https://other.invalid" });
  await send("submit", { ...submit, version: 1 }, 409);
  assert.deepEqual(await send("form", auth), restored);
});

test("addons, dates and month totals commit together, cannot be silently lost, and return clears browser access", async t => {
  const { id, send, data, first, auth, submit } = fixture(t);
  const query = { id, format: 2 };
  const enhanced = { ...submit, addedCount: 1, extrasBox: row().box, values: [[1, 3], [18, 20], [2, 0]] };
  await send("create", data);
  await send("submit", enhanced, 409);
  await send("enhance", extension(data));
  await send("submit", submit, 409);
  for (const invalid of [{ addedCount: 0 }, { addedCount: -1 }, { addedCount: 21 }, { addedCount: 0.5 },
    { extrasBox: "plain" }, { extrasBox: "x".repeat(65540) }, { values: [[1, 3], [20, 20], [0.01, 0]] },
    { values: [[1, 3], [18, 20], [13, 0]] }]) {
    await send("submit", { ...enhanced, ...invalid }, 400);
  }
  await send("submit", { ...enhanced, values: [[1, 3], [18, 20], [1, 0]] }, 422);
  const race = await Promise.all([send("submit", enhanced, null), send("submit", enhanced, null)]);
  assert.deepEqual(race.sort(), [200, 409]);
  const after = await send("form", auth);
  assert.equal(after.addedCount, 1);
  assert.equal(after.extrasBox, enhanced.extrasBox);
  assert.deepEqual(after.values, enhanced.values);
  for (const action of ["status", "close", "delete", "return", "extend"]) {
    await send(action, { id, version: 1, ref: first.ref }, 426);
  }
  const report = await send("status", query);
  const submitted = report.members.find(m => m.ref === first.ref);
  assert.equal(submitted.extrasBox, enhanced.extrasBox);
  assert.equal(submitted.addedCount, 1);
  assert.deepEqual(submitted.values, enhanced.values);
  await send("return", { ...query, ref: first.ref, version: 2 }, 409);
  const back = await send("return", { ...query, ref: first.ref, version: 1 });
  assert.deepEqual(back.members.find(m => m.ref === first.ref), { ...submitted, returned: true, version: 2 });
  const other = { ...auth, device: random() };
  for (const identity of [auth, other]) {
    const blank = await send("form", identity);
    assert.equal(blank.values, null);
    assert.equal(blank.returned, true);
    assert.ok(!("extrasBox" in blank) && !("addedCount" in blank));
  }
  const corrected = await send("submit", { ...submit, ...other, version: 2, extrasBox: row().box, addedCount: 0 });
  assert.equal(corrected.version, 3);
  assert.equal(corrected.addedCount, 0);
  assert.notEqual(corrected.extrasBox, after.extrasBox);
  const closed = await send("close", query);
  assert.equal(closed.closed, true);
  assert.deepEqual(await send("enhance", extension(data)), closed);
  await send("form", other, 410);
});

test("catalogue lifetime tracks task revocation, retention and deadline, including after concurrent initialization", async t => {
  for (const mode of ["delete", "expire", "closed"]) {
    const { sqlite, env, id, send, data, auth } = fixture(t);
    await send("create", data);
    const query = { id, format: 2 };
    const a = extension(data), b = extension(data);
    if (mode === "closed") {
      await send("close", query);
      await send("enhance", a, 409);
    } else {
      await Promise.all([send("enhance", a), send("enhance", b)]);
      const form = await send("form", auth);
      assert.ok([a,b].some(m => m.catalogBox === form.catalogBox && m.members[0].infoBox === form.infoBox));
      if (mode === "delete") {
        await send("delete", query);
        await send("create", data, 409);
      } else {
        sqlite.prepare("UPDATE duty_hours_tasks SET deadline=?").run(now() - 30 * 86400);
        await pruneDutyHours(env);
      }
      await send("enhance", a, 404);
    }
    for (const table of ["info", "catalog"]) {
      assert.equal(sqlite.prepare("SELECT COUNT(*) AS n FROM duty_hours_" + table).get().n, 0);
    }
  }
});

test("enhancement checks size caps and supports a large catalogue without repeating it in owner responses", async t => {
  const { send, data, auth } = fixture(t);
  await send("create", data);
  const meta = extension(data);
  await send("enhance", { ...meta, catalogBox: "x".repeat(1048580) }, 400);
  await send("enhance", { ...meta, ignored: "x".repeat(2097152) }, 413);
  const catalogBox = "a".repeat(1048576);
  const report = await send("enhance", { ...meta, catalogBox });
  assert.ok(JSON.stringify(report).length < 1024);
  assert.equal((await send("form", auth)).catalogBox.length, catalogBox.length);
});

test("a failed member metadata insert rolls back the whole enhancement and can be retried", async t => {
  const { send, sqlite, data, submit, auth, id } = fixture(t);
  await send("create", data);
  const original = await send("submit", submit);
  sqlite.exec(`CREATE TRIGGER reject_metadata BEFORE INSERT ON duty_hours_info
    BEGIN SELECT RAISE(ABORT, 'test transaction rollback'); END`);
  await send("enhance", extension(data), 503);
  assert.equal((await send("status", { id })).enhanced, false);
  assert.deepEqual(await send("form", auth), original);
  sqlite.exec("DROP TRIGGER reject_metadata");
  assert.equal((await send("enhance", extension(data))).enhanced, true);
  assert.deepEqual((await send("form", auth)).values, original.values);
});

test("seal only the exact reviewed roster, deadline and revisions in one write", async t => {
  const {send, data, id, submit} = fixture(t);
  const [a,b] = data.members;
  await send("create",data);
  await send("submit",submit);
  const versions = {[a.ref]:1, [b.ref]:1};
  const check = {id, format:2, versions, deadline:data.deadline};
  await send("close",check,409);
  await send("submit",{...submit, proof:b.proof, device:random(), values:[[21,23]]});
  await send("close",{...check, versions:{[b.ref]:1}},409);
  await send("close",{...check, deadline:data.deadline+1},409);
  await send("submit",{...submit,version:1});
  await send("close",check,409);
  assert.equal((await send("status",{id})).closed,false);
  const latest = {...check, versions:{...versions,[a.ref]:2}};
  assert.equal((await send("close",latest)).closed,true);
  assert.equal((await send("close",latest)).closed,true);
  await send("submit",{...submit,version:2},410);
});

test("zero is valid for every project, and confirmation never overrides a template month", async t=>{
  const {send,data,submit,auth}=fixture(t);
  await send("create",data);
  await send("enhance",extension(data));
  const input={...submit,confirm:true,addedCount:1,extrasBox:row().box};
  for (const values of [[[21,24],[0,0],[0,0]],[[21,22.99],[0,0.02],[0,0]],[[20.75,0],[0.25,0],[0.01,0]]]) {
    await send("submit",{...input,values},400);
  }
  assert.equal((await send("form",auth)).version,0);
  const exact=[[20.75,23],[0.25,0],[0,0]];
  assert.deepEqual((await send("submit",{...input,values:exact,confirm:false})).values,exact);
  const zero=[[0,0],[0,0],[0,0]];
  assert.deepEqual((await send("submit",{...input,version:1,values:zero})).values,zero);
});
