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
  await send("form", other, 423);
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
