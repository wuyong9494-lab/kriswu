// Testing-only collection. The workbook, roster and link secret stay with the
// organizer; this service receives opaque row references and encrypted projects.
const DAY = 86400;
const RETENTION = 30 * DAY;
const time = () => Math.floor(Date.now() / 1000);
const isID = s => typeof s === "string" && /^[a-f0-9]{32}$/.test(s);
const isProof = s => typeof s === "string" && /^[a-f0-9]{64}$/.test(s);
const positive = (n, max) => Number.isSafeInteger(n) && n > 0 && n <= max;
const array = (a, max) => Array.isArray(a) && positive(a.length, max);
const tasks = new Set(["create", "enhance", "status", "close", "return", "delete", "extend"]);
const staff = new Set(["form", "submit"]);
const conflict = "填报内容已更新，请刷新后核对。";
const upgrade = "该任务已支持离职时间与新增项目，请更新 App 后再操作。";
const ended = "本次填报已结束，请联系发起人。";
const missing = "未找到该任务，请确认发起账号或检查是否已过保留期。";

class HoursError extends Error {
  constructor(status, message) { super(message); this.status = status; }
}
function fail(status, message) { throw new HoursError(status, message); }
function invalid() { fail(400, "填报参数无效，请核对后重试。"); }
function respond(data, status = 200) {
  return Response.json(data, { status, headers: {
    "Cache-Control": "private, no-store", "X-Content-Type-Options": "nosniff",
    "Referrer-Policy": "no-referrer", "Cross-Origin-Resource-Policy": "same-origin",
  } });
}

async function digest(value) {
  const buf = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(value));
  return Array.from(new Uint8Array(buf), n => n.toString(16).padStart(2, "0")).join("");
}

async function readBody(request, max) {
  if (request.headers.get("Content-Type")?.split(";")[0].trim().toLowerCase() !== "application/json") {
    fail(415, "请使用 JSON 提交。");
  }
  if (!request.body) invalid();
  const reader = request.body.getReader();
  const decoder = new TextDecoder("utf-8", { fatal: true });
  let count = 0, text = "";
  try {
    for (;;) {
      const { done, value } = await reader.read();
      if (done) break;
      count += value.byteLength;
      if (count > max) {
        await reader.cancel();
        fail(413, "数据过大，请分批创建任务。");
      }
      text += decoder.decode(value, { stream: true });
    }
    const body = JSON.parse(text + decoder.decode());
    if (!isID(body?.id)) invalid();
    return body;
  } catch (error) {
    if (error instanceof HoursError) throw error;
    invalid();
  }
}

// D1 batches are transactional. No schema writes on health checks or page loads.
// Cache only finished initialization, never share request I/O across isolates.
const ready = new WeakSet();
// Additive only: old invitations, credentials, versions and submissions stay in place.
// Store the shared catalogue once rather than repeating it for up to 200 people.
function extensionTables(db) {
  return [
    db.prepare(`CREATE TABLE IF NOT EXISTS duty_hours_catalog (
      task TEXT PRIMARY KEY REFERENCES duty_hours_tasks(id) ON DELETE CASCADE,
      box TEXT NOT NULL, nonce TEXT NOT NULL)`),
    db.prepare(`CREATE TABLE IF NOT EXISTS duty_hours_info (
      task TEXT NOT NULL REFERENCES duty_hours_catalog(task) ON DELETE CASCADE,
      ref TEXT NOT NULL, box TEXT NOT NULL, PRIMARY KEY(task,ref),
      FOREIGN KEY(task,ref) REFERENCES duty_hours_members(task,ref) ON DELETE CASCADE)`),
  ];
}

export async function hasSchema(db) {
  if (ready.has(db)) return true;
  const tables = await db.prepare(`SELECT COUNT(*) AS n FROM sqlite_master WHERE type='table'
    AND name IN ('duty_hours_tasks','duty_hours_catalog','duty_hours_info')`).first();
  if (!tables.n) return false;
  if (tables.n < 3) await db.batch(extensionTables(db));
  ready.add(db);
  return true;
}
async function ensureSchema(db) {
  if (await hasSchema(db)) return;
  await db.batch([
    db.prepare(`CREATE TABLE IF NOT EXISTS duty_hours_tasks (
      id TEXT PRIMARY KEY, owner TEXT NOT NULL, signature TEXT, months TEXT NOT NULL,
      deadline INTEGER NOT NULL, closed INTEGER NOT NULL DEFAULT 0)`),
    db.prepare("CREATE INDEX IF NOT EXISTS duty_hours_owner ON duty_hours_tasks(owner, deadline)"),
    db.prepare("CREATE INDEX IF NOT EXISTS duty_hours_expiry ON duty_hours_tasks(deadline)"),
    db.prepare(`CREATE TABLE IF NOT EXISTS duty_hours_members (
      task TEXT NOT NULL REFERENCES duty_hours_tasks(id) ON DELETE CASCADE,
      ref TEXT NOT NULL, verifier TEXT NOT NULL, box TEXT NOT NULL, lines INTEGER NOT NULL,
      device TEXT, version INTEGER NOT NULL DEFAULT 0, submitted INTEGER NOT NULL DEFAULT 0,
      returned INTEGER NOT NULL DEFAULT 0, entries TEXT, PRIMARY KEY(task,ref), UNIQUE(task,verifier))`),
    db.prepare(`CREATE TABLE IF NOT EXISTS duty_hours_failures (
      bucket TEXT PRIMARY KEY, hits INTEGER NOT NULL, expires INTEGER NOT NULL)`),
    db.prepare("CREATE INDEX IF NOT EXISTS duty_hours_failures_expiry ON duty_hours_failures(expires)"),
    ...extensionTables(db),
  ]);
  ready.add(db);
}

export async function pruneDutyHours(env) {
  const db = env?.DB;
  if (!db || !await hasSchema(db)) return;
  const now = time();
  await db.batch([
    db.prepare("DELETE FROM duty_hours_tasks WHERE deadline<=?").bind(now - RETENTION),
    db.prepare("DELETE FROM duty_hours_failures WHERE expires<=?").bind(now),
  ]);
}

function memberResult(row) {
  const entries = row.entries === null ? null : JSON.parse(row.entries);
  // Plain arrays are the original, pre-enhancement format.
  const response = entries === null || Array.isArray(entries) ? { values: entries } : entries;
  return { version: row.version, submittedAt: row.submitted, returned: !!row.returned, ...response };
}

// One snapshot keeps the organizer's export consistent with the task state.
async function status(db, owner, id, format) {
  const now = time();
  const { results } = await db.prepare(`
    SELECT t.deadline,t.closed,m.ref,m.version,m.submitted,m.returned,m.entries,c.task AS enhanced
    FROM duty_hours_tasks t JOIN duty_hours_members m ON m.task=t.id
    LEFT JOIN duty_hours_catalog c ON c.task=t.id
    WHERE t.id=? AND t.owner=? AND t.signature IS NOT NULL AND t.deadline>? ORDER BY m.ref`
  ).bind(id, owner, now - RETENTION).all();
  const task = results[0];
  if (!task) fail(404, missing);
  if (format !== 2 && results.some(r => r.entries?.startsWith("{"))) fail(426, upgrade);
  // "closed" records an explicit seal. Automatic expiry can be extended.
  return { id, closed: !!task.closed, deadline: task.deadline, enhanced: !!task.enhanced,
    members: results.map(r => ({ ref: r.ref, ...memberResult(r) })) };
}

function validBox(box, max = 262144) {
  if (typeof box !== "string" || box.length < 40 || box.length > max || box.length % 4) return false;
  return /^[A-Za-z0-9+/]+={0,2}$/.test(box);
}

function validateDeadline(deadline, now) {
  if (!Number.isSafeInteger(deadline) || deadline <= now || deadline > now + 180 * DAY) {
    fail(400, "请选择未来 180 天内的截止时间。");
  }
}

async function create(db, owner, { id, months, deadline, members, format }) {
  const now = time();
  if (!Number.isSafeInteger(deadline)) invalid();
  if (!array(months, 12) || !array(members, 200)) invalid();
  const calendar = months.map(m => {
    if (typeof m?.key !== "string" || !/^\d{4}-(0[1-9]|1[0-2])$/.test(m.key) || !positive(m.days, 31)) invalid();
    return { key: m.key, days: m.days };
  });
  if (new Set(calendar.map(m => m.key)).size !== months.length) invalid();
  const refs = new Set(), proofs = new Set();
  let lines = 0;
  for (const m of members) {
    if (!isID(m?.ref) || !isProof(m.proof) || !validBox(m.box) || !positive(m.count, 200) ||
        refs.has(m.ref) || proofs.has(m.proof)) invalid();
    refs.add(m.ref);
    proofs.add(m.proof);
    lines += m.count;
  }
  if (lines > 3000) fail(400, "单次填报最多包含 3000 行项目。");
  // Neither authentication proof nor browser credential is stored as received.
  const rows = await Promise.all(members.map(async m => ({
    ref: m.ref, verifier: await digest("member:" + id + ":" + m.proof), box: m.box, count: m.count,
  })));
  rows.sort((a, b) => a.ref < b.ref ? -1 : 1);
  const signature = await digest(JSON.stringify([calendar, deadline, rows]));
  const matches = () => db.prepare("SELECT 1 FROM duty_hours_tasks WHERE id=? AND owner=? AND signature=?")
    .bind(id, owner, signature).first();
  // Recover a lost response even after the original deadline, without
  // accepting a new expired invitation or undoing a later extension.
  if (deadline <= now && await hasSchema(db) && await matches()) return status(db, owner, id, format);
  validateDeadline(deadline, now);
  await ensureSchema(db);
  // json_each allows a department of 39+ people in two SQL statements, below
  // D1's bind and per-request limits. Retries never reset a submitted member.
  await db.batch([
    db.prepare(`INSERT INTO duty_hours_tasks(id,owner,signature,months,deadline)
      SELECT ?,?,?,?,? WHERE (SELECT COUNT(*) FROM duty_hours_tasks WHERE owner=?
        AND signature IS NOT NULL AND deadline>?)<24 ON CONFLICT(id) DO NOTHING`)
      .bind(id, owner, signature, JSON.stringify(calendar), deadline, owner, now - RETENTION),
    db.prepare(`INSERT INTO duty_hours_members(task,ref,verifier,box,lines)
      SELECT ?,json_extract(value,'$.ref'),json_extract(value,'$.verifier'),
        json_extract(value,'$.box'),json_extract(value,'$.count') FROM json_each(?)
      WHERE EXISTS (SELECT 1 FROM duty_hours_tasks WHERE id=? AND owner=? AND signature=?)
      ON CONFLICT(task,ref) DO NOTHING`).bind(id, JSON.stringify(rows), id, owner, signature),
  ]);
  if (!await matches()) fail(409, "任务编号冲突或任务数量已达上限，请核对已有任务。");
  return status(db, owner, id, format);
}

async function enhance(db, owner, { id, catalogBox, members }) {
  if (!validBox(catalogBox, 1048576) || !array(members, 200)) invalid();
  const refs = new Set();
  const info = members.map(m => {
    if (!isID(m?.ref) || refs.has(m.ref) || !validBox(m.infoBox)) invalid();
    refs.add(m.ref);
    return { ref: m.ref, box: m.infoBox };
  });
  const { results } = await db.prepare(`SELECT t.signature,m.ref FROM duty_hours_tasks t
    JOIN duty_hours_members m ON m.task=t.id
    WHERE t.id=? AND t.owner=? AND t.signature IS NOT NULL AND t.deadline>?`)
    .bind(id, owner, time() - RETENTION).all();
  if (!results.length) fail(404, missing);
  if (results.length !== refs.size || results.some(m => !refs.has(m.ref))) invalid();
  // The first transaction wins. A retry may re-encrypt identical data with
  // fresh IVs, but can never replace part or all of an existing catalogue.
  const nonce = crypto.randomUUID();
  await db.batch([
    db.prepare(`INSERT INTO duty_hours_catalog(task,box,nonce)
      SELECT id,?,? FROM duty_hours_tasks WHERE id=? AND owner=? AND signature=?
        AND closed=0 AND deadline>unixepoch()-? ON CONFLICT(task) DO NOTHING`)
      .bind(catalogBox, nonce, id, owner, results[0].signature, RETENTION),
    db.prepare(`INSERT INTO duty_hours_info(task,ref,box)
      SELECT ?,json_extract(value,'$.ref'),json_extract(value,'$.box') FROM json_each(?)
      WHERE EXISTS (SELECT 1 FROM duty_hours_catalog WHERE task=? AND nonce=?)`)
      .bind(id, JSON.stringify(info), id, nonce),
  ]);
  const report = await status(db, owner, id, 2);
  if (!report.enhanced) fail(409, ended);
  return report;
}

async function manage(db, owner, action, body) {
  const { id, ref, format } = body;
  if (action === "create") return create(db, owner, body);
  if (!await hasSchema(db)) fail(404, missing);
  if (action === "enhance") return enhance(db, owner, body);
  // Do not let an older organizer mutate an upgraded task it cannot display.
  if (action !== "status" && format !== 2 && await db.prepare(`SELECT 1 FROM duty_hours_catalog c
      JOIN duty_hours_tasks t ON t.id=c.task WHERE t.id=? AND t.owner=?`).bind(id, owner).first()) fail(426, upgrade);
  // Re-check inside the write if an older client races the first enhancement.
  const compatible = format === 2 ? "" :
    " AND NOT EXISTS(SELECT 1 FROM duty_hours_catalog WHERE task=duty_hours_tasks.id)";
  if (action === "delete") {
    // Keep only a tombstone through retention so a delayed create cannot
    // resurrect the invitation after the organizer has revoked it.
    const [deleted] = await db.batch([
      db.prepare(`UPDATE duty_hours_tasks SET signature=NULL,months='[]',closed=1 WHERE id=? AND owner=?${compatible}`)
        .bind(id, owner),
      db.prepare(`DELETE FROM duty_hours_catalog WHERE task=? AND EXISTS
        (SELECT 1 FROM duty_hours_tasks WHERE id=? AND owner=? AND signature IS NULL)`).bind(id, id, owner),
      db.prepare(`DELETE FROM duty_hours_members WHERE task=? AND EXISTS
        (SELECT 1 FROM duty_hours_tasks WHERE id=? AND owner=? AND signature IS NULL)`).bind(id, id, owner),
    ]);
    if (deleted.meta.changes !== 1) fail(404, missing);
    return { ok: true };
  }
  if (action === "close") {
    // Keep old clients compatible. For a reviewed snapshot, check every member
    // in the SAME write so a last-second change cannot be sealed unnoticed.
    // Keep old over-limit submissions readable, but require correction before sealing.
    const before = await status(db,owner,id,format);
    if (!before.closed) {
      const row = await db.prepare("SELECT months FROM duty_hours_tasks WHERE id=? AND owner=?").bind(id,owner).first();
      if (!row) fail(409,conflict);
      const months = JSON.parse(row.months);
      if (before.members.some(m => !m.returned && m.values && months.some((period,i) =>
          m.values.reduce((sum,days) => sum + Math.round(days[i]*100),0) > period.days*100))) {
        fail(409,"有人超过当月工时上限，请退回修改后再结束收集。");
      }
    }
    const checked = body.versions !== undefined;
    let predicate = "", params = [];
    if (checked) {
      const versions = body.versions;
      if (!versions || Array.isArray(versions) || typeof versions !== "object" ||
          !positive(Object.keys(versions).length, 200) ||
          !Object.entries(versions).every(([ref,v]) => isID(ref) && positive(v,Number.MAX_SAFE_INTEGER)) ||
          !positive(body.deadline,Number.MAX_SAFE_INTEGER)) invalid();
      predicate = ` AND deadline=? AND signature IS NOT NULL AND
        (SELECT COUNT(*) FROM duty_hours_members WHERE task=?)=? AND NOT EXISTS
        (SELECT 1 FROM duty_hours_members m LEFT JOIN json_each(?) v ON v.key=m.ref
         WHERE m.task=? AND (v.value IS NULL OR v.value<>m.version OR m.returned<>0 OR m.submitted=0))`;
      params = [body.deadline, id, Object.keys(versions).length, JSON.stringify(versions), id];
    }
    const closed = await db.prepare(`UPDATE duty_hours_tasks SET closed=1 WHERE id=? AND owner=?${compatible}${predicate}`)
      .bind(id, owner, ...params).run();
    if (!closed.meta.changes) fail(checked ? 409 : 404, checked ? conflict : missing);
  } else if (action === "extend") {
    // Leave the creation signature unchanged. Retrying the original invitation
    // cannot shorten a deadline or undo an organizer's manual seal.
    validateDeadline(body.deadline, time());
    const updated = await db.prepare(`UPDATE duty_hours_tasks SET deadline=?
      WHERE id=? AND owner=? AND signature IS NOT NULL AND closed=0 AND deadline<?
        AND deadline>unixepoch()-?${compatible}`).bind(body.deadline, id, owner, body.deadline, RETENTION).run();
    if (!updated.meta.changes) fail(409, "只能延长未手动关闭且在保留期内的任务，请刷新核对截止时间。");
  } else if (action === "return") {
    if (!isID(ref) || !positive(body.version, Number.MAX_SAFE_INTEGER)) invalid();
    const updated = await db.prepare(`
      UPDATE duty_hours_members SET device=NULL,returned=1,version=version+1
      WHERE task=? AND ref=? AND version=? AND submitted>0 AND returned=0 AND EXISTS
      (SELECT 1 FROM duty_hours_tasks WHERE id=? AND owner=? AND closed=0 AND deadline>unixepoch()${compatible})`
    ).bind(id, ref, body.version, id, owner).run();
    if (!updated.meta.changes) fail(409, "任务已结束或提交已变化，请刷新核对后再退回。");
  }
  return status(db, owner, id, format);
}

// Use integer hundredths throughout, including sums such as 0.1 + 0.2.
function validateSubmission(body, lines, calendar, enhanced) {
  const { values, confirm, version } = body;
  const hasExtras = body.addedCount !== undefined || body.extrasBox !== undefined;
  if (enhanced !== hasExtras) fail(409, "项目清单已更新，请重新打开原链接后填写。");
  if (enhanced && (!Number.isInteger(body.addedCount) || body.addedCount < 0 || body.addedCount > 20 ||
      !validBox(body.extrasBox, 65536))) invalid();
  const count = enhanced ? body.addedCount : 0;
  if (!Array.isArray(values) || values.length !== lines + count || !Number.isSafeInteger(version) ||
      version < 0 || typeof confirm !== "boolean") invalid();
  const totals = calendar.map(() => 0);
  for (const row of values) {
    if (!Array.isArray(row) || row.length !== calendar.length) invalid();
    for (let i = 0; i < row.length; i++) {
      const n = row[i];
      if (typeof n !== "number" || n < 0 || n > 31 || n !== Math.round(n * 100) / 100) {
        fail(400, "每项请填 0 至 31 天，最多保留两位小数。");
      }
      totals[i] += Math.round(n * 100);
    }
  }
  const excess = totals.findIndex((n,i) => n > calendar[i].days * 100);
  if (excess >= 0) {
    const month = calendar[excess];
    fail(400, month.key + " 合计最多 " + month.days + " 天，请减少 " +
      (totals[excess] - month.days*100)/100 + " 天。");
  }
  if (!confirm && totals.some((t, i) => t !== calendar[i].days * 100)) {
    fail(422, "合计与标准天数不符，请核对后确认差异再提交。");
  }
}

// Only failed credentials count. Coworkers sharing the same office IP can
// submit at once. Combine a short per-network limit with a per-task limit.
async function buckets(request, id) {
  const ip = request.headers.get("CF-Connecting-IP") || "unknown";
  const slot = Math.floor(time() / 300);
  const prefix = id + ":" + slot + ":";
  return { network: await digest(prefix + "ip:" + ip), task: await digest(prefix + "all"), expires: (slot + 1) * 300 };
}

async function employee(db, request, action, body) {
  const { id, proof, device } = body;
  if (!isProof(proof) || !isID(device)) invalid();
  if (!await hasSchema(db)) fail(410, ended);
  const [rate, verifier, binding] = await Promise.all([
    buckets(request, id), digest("member:" + id + ":" + proof), digest("browser:" + id + ":" + device),
  ]);
  const limited = await db.prepare(`SELECT 1 FROM duty_hours_failures
    WHERE (bucket=? AND hits>=15) OR (bucket=? AND hits>=60)`).bind(rate.network, rate.task).first();
  if (limited) fail(429, "核对次数过多，请 5 分钟后再试。");
  const row = await db.prepare(`
    SELECT t.deadline,t.closed,t.months,m.box,m.lines,m.device,m.version,m.submitted,m.returned,m.entries,
      c.box AS catalogBox,i.box AS infoBox
    FROM duty_hours_tasks t LEFT JOIN duty_hours_members m ON m.task=t.id AND m.verifier=?
    LEFT JOIN duty_hours_catalog c ON c.task=m.task
    LEFT JOIN duty_hours_info i ON i.task=m.task AND i.ref=m.ref
    WHERE t.id=? AND t.signature IS NOT NULL`).bind(verifier, id).first();
  if (!row || row.closed || row.deadline <= time()) fail(410, ended);
  if (!row.box) {
    await db.batch([rate.network, rate.task].map(bucket =>
      db.prepare(`INSERT INTO duty_hours_failures(bucket,hits,expires) VALUES(?,1,?)
        ON CONFLICT(bucket) DO UPDATE SET hits=hits+1 WHERE hits<60`).bind(bucket, rate.expires)));
    fail(403, "信息不匹配，请核对姓名、员工编号和填报链接。");
  }
  if (row.device && row.device !== binding) fail(423, "这份工时已经提交，无需重复填写。查看或修改请用首次提交时的微信或浏览器。无法使用原浏览器时，请联系发起人核对后退回。");
  const months = JSON.parse(row.months);
  const result = { months, deadline: row.deadline, box: row.box };
  const enhanced = !!row.catalogBox;
  if (enhanced) {
    if (!row.infoBox) fail(409, conflict);
    result.infoBox = row.infoBox;
    result.catalogBox = row.catalogBox;
  }
  if (action === "form") {
    // A return permits a different browser to resubmit, never to read a
    // previous browser's entries. The organizer retains them for review.
    if (row.returned) return { ...result, version: row.version, submittedAt: 0, returned: true, values: null };
    return { ...result, ...memberResult(row) };
  }
  validateSubmission(body, row.lines, months, enhanced);
  if (row.version !== body.version) fail(409, conflict);
  const entries = enhanced ? {
    values: body.values, addedCount: body.addedCount, extrasBox: body.extrasBox,
  } : body.values;
  // A stale form cannot win a race against enhancement, closure or a return.
  const written = await db.prepare(`
    UPDATE duty_hours_members SET device=?,entries=?,returned=0,submitted=unixepoch(),version=version+1
    WHERE task=? AND verifier=? AND version=? AND (device IS NULL OR device=?) AND EXISTS
      (SELECT 1 FROM duty_hours_tasks WHERE id=? AND closed=0 AND deadline>unixepoch())
      AND EXISTS(SELECT 1 FROM duty_hours_catalog WHERE task=?)=?
    RETURNING version,submitted,returned,entries`
  ).bind(binding, JSON.stringify(entries), id, verifier, body.version, binding, id, id, Number(enhanced)).first();
  if (!written) fail(409, conflict);
  return { ...result, ...memberResult(written) };
}

export async function handleDutyHours(request, env, ownerID, transferNotice) {
  try {
    const url = new URL(request.url);
    const action = url.pathname.split("/").pop();
    if (url.pathname !== "/v1/hours/" + action || (!tasks.has(action) && !staff.has(action))) fail(404, "接口不存在。");
    if (request.method !== "POST") fail(405, "请使用 POST 提交。");
    const origin = request.headers.get("Origin");
    if (origin && origin !== url.origin) fail(403, "请重新打开原始填报链接。");
    if (tasks.has(action) && !(typeof ownerID === "string" && ownerID.trim())) fail(401, "请登录后管理填报。");
    const sizes = { create: 1572864, enhance: 2097152, submit: 98304 };
    const body = await readBody(request, sizes[action] || 65536);
    if (transferNotice) {
      const notice = await transferNotice(env.DB,body.id,ownerID);
      if (notice) fail(409,notice);
    }
    return respond(await (staff.has(action)
      ? employee(env.DB, request, action, body) : manage(env.DB, ownerID, action, body)));
  } catch (error) {
    if (error instanceof HoursError) return respond({ error: error.message }, error.status);
    return respond({ error: "填报服务暂不可用，请稍后重试。" }, 503);
  }
}
