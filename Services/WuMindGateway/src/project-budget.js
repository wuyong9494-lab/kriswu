// The wallet and the project share one reservation row. All projects are
// private to the authenticated user. The client never supplies a price.
export class ProjectBudgetError extends Error {
  constructor(code, message, status = 409) {
    super(message);
    this.code = code;
    this.status = status;
  }
}

const routes = new Set([
  "/v1/chat/completions", "/v1/images/generations", "/v1/images/edits",
  "/v1/videos", "/v1/videos/extend", "/v1/videos/lip-sync",
  "/v1/audio/speech", "/v1/audio/transcriptions",
]);

function invalid() {
  throw new ProjectBudgetError("project_budget_invalid", "项目预算参数无效，请刷新后重试。", 400);
}

function projectIDFor(request) {
  const id = request.headers.get("X-WuMind-Project-ID");
  if (!id || !/^[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}$/i.test(id)) invalid();
  return id.toLowerCase();
}

function checkedAmount(n) {
  if (!Number.isSafeInteger(n) || n < 0) invalid();
  return n;
}

function headerAmount(request, name, optional = false) {
  const value = request.headers.get(name);
  if (value === null && optional) return 0;
  if (!value || !/^[0-9]+$/.test(value)) invalid();
  return checkedAmount(Number(value));
}

export function budgetRequest(request, path) {
  if (request.method !== "POST" || !routes.has(path)) {
    throw new ProjectBudgetError("project_budget_unsupported", "该操作尚未接入项目预算。", 404);
  }
  const key = request.headers.get("Idempotency-Key");
  if (!key || !/^[A-Za-z0-9_.:-]{1,96}$/.test(key)) invalid();
  return {
    projectID: projectIDFor(request),
    cap: headerAmount(request, "X-WuMind-Project-Cap-Micros") || null,
    prior: headerAmount(request, "X-WuMind-Project-Prior-Micros", true),
    key, path,
  };
}

export function assertProjectMatches(budget, reservation) {
  if (!budget && !reservation?.project_id) return;
  if (!budget || reservation?.project_id !== budget.projectID ||
      !budget.fingerprint || reservation?.request_fingerprint !== budget.fingerprint) {
    throw new ProjectBudgetError("project_request_conflict", "同一请求编号已用于其他项目或内容，未重新提交。");
  }
  if (reservation.status === "expired" || reservation.error_note === "result_pending") {
    throw new ProjectBudgetError("project_request_pending", "原任务结果仍待确认，请查询原任务，未重新提交。");
  }
}

// Called after authentication and normal JSON parsing, so large media bodies
// are not cloned or consumed twice. Sort object keys for stable Swift retries.
export async function bindProjectPayload(env, userID, body) {
  const budget = env.projectBudget;
  if (!budget || budget.fingerprint) return;
  const payload = JSON.stringify([budget.path, body], (_, item) => {
    if (!item || Array.isArray(item) || typeof item !== "object") return item;
    return Object.fromEntries(Object.keys(item).sort().map(key => [key, item[key]]));
  });
  const bytes = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(payload));
  budget.userID = userID;
  budget.fingerprint = Array.from(new Uint8Array(bytes), x => x.toString(16).padStart(2, "0")).join("");
  // Videos can return an existing job before reaching the billing kernel.
  if (budget.path.startsWith("/v1/videos")) {
    const existing = await env.DB.prepare(
      "SELECT project_id, request_fingerprint, status, error_note FROM credit_reservations WHERE user_id = ? AND idempotency_key = ?"
    ).bind(userID, budget.key).first();
    if (existing) assertProjectMatches(budget, existing);
  }
}

export async function markPending(db, userID, reservationID) {
  await db.prepare(
    "UPDATE credit_reservations SET error_note = 'result_pending' WHERE id = ? AND user_id = ? AND status = 'reserved' AND project_id IS NOT NULL"
  ).bind(reservationID, userID).run();
}

export function changedBudget() {
  return new ProjectBudgetError("project_budget_changed", "本集预算已在其他设备更改，请刷新预算后再确认。");
}

export function exceededBudget() {
  return new ProjectBudgetError("project_budget_exceeded", "本集剩余预算不足，已暂停。请先核对在途任务和预算。");
}

// The primary key isolates two accounts even when they edit copies of the same project.
export function bindBudgetStatement(db, userID, budget) {
  return db.prepare(
    "INSERT INTO project_budgets (user_id, project_id, cap_micros, prior_micros) VALUES (?, ?, ?, ?) ON CONFLICT(user_id, project_id) DO NOTHING"
  ).bind(userID, budget.projectID, budget.cap, budget.prior);
}

export async function readBudget(db, userID, projectID) {
  const row = await db.prepare(
    "SELECT b.cap_micros, b.revision, b.prior_micros + " +
    "COALESCE(SUM(CASE WHEN r.status='settled' THEN r.actual_micros ELSE 0 END),0) AS spent, " +
    "COALESCE(SUM(CASE WHEN r.status='reserved' THEN r.reserved_micros ELSE 0 END),0) AS held " +
    "FROM project_budgets b LEFT JOIN credit_reservations r ON r.user_id=b.user_id AND r.project_id=b.project_id " +
    "WHERE b.user_id=? AND b.project_id=? GROUP BY b.user_id,b.project_id"
  ).bind(userID, projectID).first();
  return {
    version: 1, projectID, revision: row?.revision ?? 0,
    capMicros: row?.cap_micros ?? null, spentMicros: row?.spent ?? 0, reservedMicros: row?.held ?? 0,
  };
}

export async function handleProjectBudget(request, env, { authenticateUser, json, releaseExpiredReservations }) {
  const user = await authenticateUser(request, env);
  if (!user) return json({ error: "未授权。" }, 401);
  const projectID = projectIDFor(request);
  if (request.method === "PUT") {
    let body;
    try { body = await request.json(); } catch { invalid(); }
    if (!body || !Number.isSafeInteger(body.revision) || body.revision < 0) invalid();
    const cap = body.capMicros === null ? null : checkedAmount(body.capMicros);
    if (cap === 0) invalid();
    const prior = checkedAmount(body.priorMicros ?? 0);
    // Never replace the migration balance, nor accept a stale user's edit.
    const result = body.revision === 0
      ? await bindBudgetStatement(env.DB, user.id, { projectID, cap, prior }).run()
      : await env.DB.prepare(
          "UPDATE project_budgets SET cap_micros=?, revision=revision+1 WHERE user_id=? AND project_id=? AND revision=?"
        ).bind(cap, user.id, projectID, body.revision).run();
    if (result.meta?.changes !== 1) throw changedBudget();
  }
  await releaseExpiredReservations(env, user.id);
  const state = await readBudget(env.DB, user.id, projectID);
  return json(state);
}

// Short-lived replays are optional. Purging a payload never removes the
// settled request ID, and therefore cannot turn a retry into a new charge.
export const AUDIO_REPLAY_SECONDS = 3600;

export async function expireAudioReplay(db, userID, row) {
  if (!row.response_json) return true;
  const timestamp = Date.parse(String(row.settled_at || "").replace(" ", "T") + "Z");
  if (Number.isFinite(timestamp) && timestamp > Date.now() - AUDIO_REPLAY_SECONDS * 1000) return false;
  await db.prepare(
    "UPDATE credit_reservations SET response_json=NULL WHERE user_id=? AND id=? AND kind IN ('audio_tts','audio_stt')"
  ).bind(userID, row.id).run();
  return true;
}

export async function clearAudioCache(request, env, { authenticateUser, json }) {
  const user = await authenticateUser(request, env);
  if (!user) return json({ error: "未授权。" }, 401);
  const result = await env.DB.prepare(
    "UPDATE credit_reservations SET response_json=NULL WHERE user_id=? AND response_json IS NOT NULL AND kind IN ('audio_tts','audio_stt')"
  ).bind(user.id).run();
  return json({ ok: true, cleared: Number(result.meta?.changes ?? 0) });
}
