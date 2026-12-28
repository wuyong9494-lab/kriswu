/**
 * Non-destructive, idempotent in-place D1 schema upgrader.
 * Safely adds new columns and tables to an existing WUMIND D1 database
 * without ever dropping tables or wiping existing user balances/ledgers.
 */

const upgradedDBs = new WeakSet();
const inflightUpgrades = new WeakMap();

/** `config` row recording which additive-upgrade revision this D1 database already carries. */
export const SCHEMA_VERSION_CONFIG_KEY = "schema_version";

/**
 * Cold-start fast path: every new Worker isolate used to replay 30+ sequential
 * `PRAGMA table_info` / `CREATE ... IF NOT EXISTS` D1 round-trips (~300-900 ms TTFB).
 * Once a database is fully upgraded we stamp `config.schema_version`; later isolates
 * then need exactly ONE `SELECT` to confirm the schema is current.
 *
 * The version is a fingerprint of the upgrade routine's own source, so any future
 * column/table added to `runAdditiveUpgrades` automatically invalidates the stamp
 * and re-runs the (idempotent, non-destructive) upgrade — no manual bump to forget.
 */
export async function ensureSchemaUpgraded(env) {
  if (!env?.DB) return;
  const db = env.DB;
  if (upgradedDBs.has(db)) return;
  const pending = inflightUpgrades.get(db);
  if (pending) return pending;

  const work = (async () => {
    if (await readSchemaVersion(db) === CURRENT_SCHEMA_VERSION) {
      upgradedDBs.add(db);
      return;
    }
    await runAdditiveUpgrades(env);
    await writeSchemaVersion(db);
    upgradedDBs.add(db);
  })();
  inflightUpgrades.set(db, work);
  try {
    await work;
  } finally {
    inflightUpgrades.delete(db);
  }
}

async function readSchemaVersion(db) {
  try {
    const row = await db.prepare("SELECT value FROM config WHERE key = ?").bind(SCHEMA_VERSION_CONFIG_KEY).first();
    return row?.value ?? null;
  } catch {
    // Fresh / partial database without a `config` table yet: fall through to the full upgrade.
    return null;
  }
}

async function writeSchemaVersion(db) {
  try {
    await db.prepare(
      "INSERT INTO config (key, value, updated_at) VALUES (?, ?, datetime('now')) " +
      "ON CONFLICT(key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at"
    ).bind(SCHEMA_VERSION_CONFIG_KEY, CURRENT_SCHEMA_VERSION).run();
  } catch {
    // Never fail a user request because the stamp could not be written; the next
    // isolate will simply run the idempotent upgrade again.
  }
}

function fnv1a32(text) {
  let hash = 0x811c9dc5;
  for (let i = 0; i < text.length; i += 1) {
    hash ^= text.charCodeAt(i);
    hash = Math.imul(hash, 0x01000193) >>> 0;
  }
  return hash.toString(16).padStart(8, "0");
}

async function runAdditiveUpgrades(env) {
  // Scope column snapshots to one attempt. A retry or a different D1 must
  // always see the real schema, including any work completed before failure.
  const columns = new Map();
  async function ensureColumn(db, table, column, definition) {
    if (!columns.has(table)) {
      const info = await db.prepare(`PRAGMA table_info(${table})`).all();
      columns.set(table, new Set((info.results || []).map(r => String(r.name).toLowerCase())));
    }
    const cols = columns.get(table);
    if (cols.has(column.toLowerCase())) return;
    try {
      await db.prepare(`ALTER TABLE ${table} ADD COLUMN ${column} ${definition}`).run();
    } catch (err) {
      if (!String(err?.message || err || "").toLowerCase().includes("duplicate column")) throw err;
    }
    cols.add(column.toLowerCase());
  }

  // 1. Non-destructive additive columns on existing tables
  await ensureColumn(env.DB, "users", "reserved_micros", "INTEGER NOT NULL DEFAULT 0");
  await ensureColumn(env.DB, "users", "sandbox_reserved_micros", "INTEGER NOT NULL DEFAULT 0");
  await ensureColumn(env.DB, "users", "purchased_recharged_micros", "INTEGER NOT NULL DEFAULT 0");
  await ensureColumn(env.DB, "users", "admin_granted_micros", "INTEGER NOT NULL DEFAULT 0");
  await ensureColumn(env.DB, "users", "upstream_spent_micros", "INTEGER NOT NULL DEFAULT 0");
  await ensureColumn(env.DB, "users", "billing_exempt", "INTEGER NOT NULL DEFAULT 0");
  await ensureColumn(env.DB, "users", "admin_daily_cost_cap_micros", "INTEGER NOT NULL DEFAULT 0");
  await ensureColumn(env.DB, "users", "registered_role", "TEXT NOT NULL DEFAULT 'user'");

  await ensureColumn(env.DB, "ledger", "balance_before_micros", "INTEGER");
  await ensureColumn(env.DB, "ledger", "environment", "TEXT NOT NULL DEFAULT 'production'");
  await ensureColumn(env.DB, "ledger", "operator_id", "TEXT");
  await ensureColumn(env.DB, "ledger", "reservation_id", "TEXT");
  await ensureColumn(env.DB, "ledger", "upstream_cost_micros", "INTEGER NOT NULL DEFAULT 0");

  // 2. Non-destructive additive tables
  const ddls = [
    `CREATE TABLE IF NOT EXISTS credit_reservations (
      id TEXT PRIMARY KEY,
      user_id TEXT NOT NULL,
      idempotency_key TEXT,
      kind TEXT NOT NULL,
      model_id TEXT NOT NULL DEFAULT '',
      environment TEXT NOT NULL DEFAULT 'production',
      reserved_micros INTEGER NOT NULL,
      actual_micros INTEGER NOT NULL DEFAULT 0,
      status TEXT NOT NULL DEFAULT 'reserved',
      response_json TEXT,
      error_note TEXT,
      created_at TEXT NOT NULL DEFAULT (datetime('now')),
      settled_at TEXT,
      expires_epoch INTEGER NOT NULL
    )`,
    `CREATE TABLE IF NOT EXISTS project_budgets (
      user_id TEXT NOT NULL,
      project_id TEXT NOT NULL,
      cap_micros INTEGER CHECK (cap_micros > 0),
      prior_micros INTEGER NOT NULL DEFAULT 0 CHECK (prior_micros >= 0),
      revision INTEGER NOT NULL DEFAULT 1,
      PRIMARY KEY(user_id, project_id)
    )`,
    `CREATE TRIGGER IF NOT EXISTS purge_user_replays AFTER DELETE ON users
    BEGIN
      UPDATE credit_reservations SET response_json = NULL,
        status = CASE WHEN status = 'reserved' THEN 'expired' ELSE status END
        WHERE user_id = OLD.id;
      DELETE FROM project_budgets WHERE user_id = OLD.id;
    END`,
    `CREATE TABLE IF NOT EXISTS admin_credit_audit (
      id TEXT PRIMARY KEY,
      idempotency_key TEXT UNIQUE,
      operator_id TEXT NOT NULL,
      target_user_id TEXT NOT NULL,
      environment TEXT NOT NULL DEFAULT 'production',
      amount_micros INTEGER NOT NULL,
      balance_before_micros INTEGER NOT NULL,
      balance_after_micros INTEGER NOT NULL,
      note TEXT NOT NULL,
      created_at TEXT NOT NULL DEFAULT (datetime('now'))
    )`,
    `CREATE TABLE IF NOT EXISTS model_catalog (
      model_id TEXT PRIMARY KEY,
      upstream_provider TEXT NOT NULL,
      vendor TEXT NOT NULL DEFAULT '',
      display_name TEXT NOT NULL,
      capabilities_json TEXT NOT NULL DEFAULT '["chat"]',
      pricing_mode TEXT NOT NULL DEFAULT 'token',
      input_price_per_million REAL NOT NULL DEFAULT 0,
      output_price_per_million REAL NOT NULL DEFAULT 0,
      unit_price_yuan REAL NOT NULL DEFAULT 0,
      official_reference_note TEXT NOT NULL DEFAULT '',
      supports_thinking INTEGER NOT NULL DEFAULT 0,
      supported_params_json TEXT NOT NULL DEFAULT '{}',
      enabled INTEGER NOT NULL DEFAULT 0,
      probe_status TEXT NOT NULL DEFAULT 'unverified',
      probe_endpoint TEXT NOT NULL DEFAULT '',
      probe_message TEXT NOT NULL DEFAULT '',
      probe_latency_ms INTEGER NOT NULL DEFAULT 0,
      last_probed_at TEXT,
      discovered_from TEXT NOT NULL DEFAULT '',
      deprecated INTEGER NOT NULL DEFAULT 0,
      updated_at TEXT NOT NULL DEFAULT (datetime('now'))
    )`,
    `CREATE TABLE IF NOT EXISTS video_jobs (
      id TEXT PRIMARY KEY,
      user_id TEXT NOT NULL,
      upstream_job_id TEXT NOT NULL,
      upstream_route TEXT NOT NULL,
      upstream_base_url TEXT NOT NULL DEFAULT '',
      model_id TEXT NOT NULL,
      reservation_id TEXT NOT NULL,
      seconds INTEGER NOT NULL DEFAULT 4,
      size TEXT NOT NULL DEFAULT '1280x720',
      status TEXT NOT NULL DEFAULT 'queued',
      progress INTEGER NOT NULL DEFAULT 0,
      download_url TEXT,
      error_message TEXT,
      is_admin_exempt INTEGER NOT NULL DEFAULT 0,
      estimated_cost_micros INTEGER NOT NULL DEFAULT 0,
      work_id TEXT,
      created_at TEXT NOT NULL DEFAULT (datetime('now')),
      updated_at TEXT NOT NULL DEFAULT (datetime('now'))
    )`,
    `CREATE TABLE IF NOT EXISTS user_works (
      id TEXT PRIMARY KEY,
      user_id TEXT NOT NULL,
      work_type TEXT NOT NULL,
      title TEXT NOT NULL DEFAULT '',
      prompt TEXT NOT NULL DEFAULT '',
      model_id TEXT NOT NULL DEFAULT '',
      params_json TEXT NOT NULL DEFAULT '{}',
      reference_assets_json TEXT NOT NULL DEFAULT '[]',
      status TEXT NOT NULL DEFAULT 'queued',
      progress INTEGER NOT NULL DEFAULT 0,
      upstream_job_id TEXT,
      idempotency_key TEXT,
      error_message TEXT,
      preview_base64 TEXT,
      asset_mime TEXT,
      asset_base64 TEXT,
      asset_object_key TEXT,
      asset_size_bytes INTEGER NOT NULL DEFAULT 0,
      asset_sha256 TEXT,
      asset_sync_state TEXT NOT NULL DEFAULT 'local_only',
      project_json TEXT,
      project_object_key TEXT,
      project_size_bytes INTEGER NOT NULL DEFAULT 0,
      timing_json TEXT,
      version_number INTEGER NOT NULL DEFAULT 1,
      parent_work_id TEXT,
      created_at TEXT NOT NULL DEFAULT (datetime('now')),
      updated_at TEXT NOT NULL DEFAULT (datetime('now'))
    )`,
    `CREATE TABLE IF NOT EXISTS pricing_versions (
      version INTEGER PRIMARY KEY AUTOINCREMENT,
      fx_usd_to_cny REAL NOT NULL,
      markup_multiplier REAL NOT NULL,
      source_url TEXT NOT NULL DEFAULT 'https://aihubmix.com/models',
      changed_count INTEGER NOT NULL DEFAULT 0,
      pending_count INTEGER NOT NULL DEFAULT 0,
      snapshot_json TEXT NOT NULL DEFAULT '{}',
      operator_id TEXT NOT NULL DEFAULT 'admin',
      approved_at TEXT NOT NULL DEFAULT (datetime('now'))
    )`,
    `CREATE UNIQUE INDEX IF NOT EXISTS idx_ledger_reservation_id ON ledger(reservation_id) WHERE reservation_id IS NOT NULL`,
    `CREATE INDEX IF NOT EXISTS idx_reservations_user_status ON credit_reservations(user_id, status, expires_epoch)`,
    `CREATE UNIQUE INDEX IF NOT EXISTS idx_reservations_user_idem ON credit_reservations(user_id, idempotency_key) WHERE idempotency_key IS NOT NULL`,
    `CREATE INDEX IF NOT EXISTS idx_admin_audit_target ON admin_credit_audit(target_user_id, created_at DESC)`,
    `CREATE INDEX IF NOT EXISTS idx_model_catalog_enabled ON model_catalog(enabled, deprecated, probe_status)`,
    `CREATE INDEX IF NOT EXISTS idx_video_jobs_user ON video_jobs(user_id, created_at DESC)`,
    `CREATE INDEX IF NOT EXISTS idx_user_works_owner_type ON user_works(user_id, work_type, updated_at DESC)`,
    `CREATE UNIQUE INDEX IF NOT EXISTS idx_user_works_owner_idem ON user_works(user_id, idempotency_key) WHERE idempotency_key IS NOT NULL`,
  ];

  // Avoid replaying every CREATE statement on an existing installation.
  // Keep IF NOT EXISTS for concurrent upgrades from other isolates.
  const objects = await env.DB.prepare("SELECT type, name FROM sqlite_master WHERE type IN ('table','index','trigger')").all();
  const installed = new Set((objects.results || []).map(r => r.type + ":" + r.name));
  for (const sql of ddls) {
    const match = /^CREATE (?:UNIQUE )?(TABLE|INDEX|TRIGGER) IF NOT EXISTS (\w+)\b/.exec(sql);
    if (match && installed.has(match[1].toLowerCase() + ":" + match[2])) continue;
    await env.DB.prepare(sql).run();
  }

  // Upgrade existing model_catalog table for unified 1.5x official-base server pricing
  await ensureColumn(env.DB, "model_catalog", "cache_price_per_million", "REAL NOT NULL DEFAULT 0");
  await ensureColumn(env.DB, "model_catalog", "official_input_usd_per_million", "REAL");
  await ensureColumn(env.DB, "model_catalog", "official_output_usd_per_million", "REAL");
  await ensureColumn(env.DB, "model_catalog", "official_cache_usd_per_million", "REAL");
  await ensureColumn(env.DB, "model_catalog", "official_unit_usd", "REAL");
  await ensureColumn(env.DB, "model_catalog", "fx_usd_to_cny", "REAL NOT NULL DEFAULT 7.25");
  await ensureColumn(env.DB, "model_catalog", "markup_multiplier", "REAL NOT NULL DEFAULT 1.5");
  await ensureColumn(env.DB, "model_catalog", "pricing_status", "TEXT NOT NULL DEFAULT 'pending_pricing'");
  await ensureColumn(env.DB, "model_catalog", "price_version", "INTEGER NOT NULL DEFAULT 1");
  await ensureColumn(env.DB, "model_catalog", "last_synced_at", "TEXT");

  // Upgrade existing credit_reservations & video_jobs tables to lock submission-time price_version
  await ensureColumn(env.DB, "credit_reservations", "project_id", "TEXT");
  await ensureColumn(env.DB, "credit_reservations", "request_fingerprint", "TEXT");
  await env.DB.prepare("CREATE INDEX IF NOT EXISTS idx_credit_project ON credit_reservations(user_id,project_id,status) WHERE project_id IS NOT NULL").run();
  await env.DB.prepare(
    "CREATE INDEX IF NOT EXISTS idx_audio_cache_expiry ON credit_reservations(settled_at) WHERE response_json IS NOT NULL AND kind IN ('audio_tts','audio_stt')"
  ).run();
  await ensureColumn(env.DB, "credit_reservations", "price_version", "INTEGER NOT NULL DEFAULT 1");
  await ensureColumn(env.DB, "video_jobs", "is_admin_exempt", "INTEGER NOT NULL DEFAULT 0");
  await ensureColumn(env.DB, "video_jobs", "estimated_cost_micros", "INTEGER NOT NULL DEFAULT 0");
  await ensureColumn(env.DB, "video_jobs", "price_version", "INTEGER NOT NULL DEFAULT 1");
  await ensureColumn(env.DB, "video_jobs", "work_id", "TEXT");

  // Upgrade existing user_works table for private Cloudflare R2 object storage metadata
  await ensureColumn(env.DB, "user_works", "asset_object_key", "TEXT");
  await ensureColumn(env.DB, "user_works", "asset_size_bytes", "INTEGER NOT NULL DEFAULT 0");
  await ensureColumn(env.DB, "user_works", "asset_sha256", "TEXT");
  await ensureColumn(env.DB, "user_works", "asset_sync_state", "TEXT NOT NULL DEFAULT 'local_only'");
  await ensureColumn(env.DB, "user_works", "project_object_key", "TEXT");
  await ensureColumn(env.DB, "user_works", "project_size_bytes", "INTEGER NOT NULL DEFAULT 0");

  // Upgrade existing schedules table (or create if legacy DB predates schedules) + add schedule_runs
  await env.DB.prepare(
    `CREATE TABLE IF NOT EXISTS schedules (
      id TEXT PRIMARY KEY,
      user_id TEXT NOT NULL,
      title TEXT NOT NULL,
      prompt TEXT NOT NULL,
      model_id TEXT NOT NULL DEFAULT 'deepseek-reasoner',
      interval_minutes INTEGER NOT NULL DEFAULT 1440,
      enabled INTEGER NOT NULL DEFAULT 1,
      next_run_epoch INTEGER NOT NULL,
      last_run_at TEXT,
      last_answer TEXT,
      last_cost_micros INTEGER NOT NULL DEFAULT 0,
      created_at TEXT NOT NULL DEFAULT (datetime('now'))
    )`
  ).run();
  await ensureColumn(env.DB, "schedules", "recurrence_kind", "TEXT NOT NULL DEFAULT 'daily'");
  await ensureColumn(env.DB, "schedules", "timezone", "TEXT NOT NULL DEFAULT 'Asia/Shanghai'");
  await ensureColumn(env.DB, "schedules", "schedule_hour", "INTEGER NOT NULL DEFAULT 8");
  await ensureColumn(env.DB, "schedules", "schedule_minute", "INTEGER NOT NULL DEFAULT 30");
  await ensureColumn(env.DB, "schedules", "schedule_weekday", "INTEGER NOT NULL DEFAULT 2");
  await ensureColumn(env.DB, "schedules", "execution_mode", "TEXT NOT NULL DEFAULT 'ai_run'");
  await ensureColumn(env.DB, "schedules", "status", "TEXT NOT NULL DEFAULT 'active'");
  await ensureColumn(env.DB, "schedules", "run_count", "INTEGER NOT NULL DEFAULT 0");
  await ensureColumn(env.DB, "schedules", "claiming_until_epoch", "INTEGER NOT NULL DEFAULT 0");
  await ensureColumn(env.DB, "schedules", "last_run_status", "TEXT");
  await ensureColumn(env.DB, "schedules", "last_error", "TEXT");
  await ensureColumn(env.DB, "schedules", "updated_at", "TEXT");

  await env.DB.prepare(
    `CREATE TABLE IF NOT EXISTS schedule_runs (
      id TEXT PRIMARY KEY,
      schedule_id TEXT NOT NULL,
      user_id TEXT NOT NULL,
      idempotency_key TEXT NOT NULL UNIQUE,
      scheduled_for_epoch INTEGER NOT NULL,
      execution_mode TEXT NOT NULL DEFAULT 'ai_run',
      status TEXT NOT NULL,
      model_id TEXT NOT NULL DEFAULT '',
      answer_text TEXT,
      failure_reason TEXT,
      cost_micros INTEGER NOT NULL DEFAULT 0,
      prompt_tokens INTEGER NOT NULL DEFAULT 0,
      completion_tokens INTEGER NOT NULL DEFAULT 0,
      executed_at TEXT NOT NULL DEFAULT (datetime('now'))
    )`
  ).run();
  await env.DB.prepare("CREATE INDEX IF NOT EXISTS idx_schedule_runs_schedule ON schedule_runs(schedule_id, executed_at DESC)").run();
  await env.DB.prepare("CREATE INDEX IF NOT EXISTS idx_schedule_runs_user ON schedule_runs(user_id, executed_at DESC)").run();

  await env.DB.prepare(
    `CREATE TABLE IF NOT EXISTS client_telemetry_events (
      id TEXT PRIMARY KEY,
      user_id TEXT,
      app_version TEXT NOT NULL,
      build_number TEXT NOT NULL,
      os_version TEXT NOT NULL DEFAULT '',
      device_class TEXT NOT NULL DEFAULT 'iOS',
      kind TEXT NOT NULL DEFAULT 'metrickit_summary',
      hang_count INTEGER NOT NULL DEFAULT 0,
      max_hang_ms INTEGER NOT NULL DEFAULT 0,
      crash_count INTEGER NOT NULL DEFAULT 0,
      peak_memory_mb INTEGER NOT NULL DEFAULT 0,
      launch_p50_ms INTEGER NOT NULL DEFAULT 0,
      created_at TEXT NOT NULL DEFAULT (datetime('now'))
    )`
  ).run();
  await env.DB.prepare("CREATE INDEX IF NOT EXISTS idx_client_telemetry_created ON client_telemetry_events(created_at DESC)").run();

  await env.DB.prepare(
    `CREATE TABLE IF NOT EXISTS gateway_alerts_log (
      alert_key TEXT PRIMARY KEY,
      severity TEXT NOT NULL,
      title TEXT NOT NULL,
      detail TEXT NOT NULL,
      last_emitted_epoch INTEGER NOT NULL DEFAULT 0,
      webhook_sent INTEGER NOT NULL DEFAULT 0
    )`
  ).run();

  await env.DB.prepare(
    `CREATE TABLE IF NOT EXISTS gateway_rate_limits (
      bucket_key TEXT PRIMARY KEY,
      count INTEGER NOT NULL DEFAULT 0,
      window_start_epoch INTEGER NOT NULL DEFAULT 0,
      updated_at TEXT NOT NULL DEFAULT (datetime('now'))
    )`
  ).run();
  await env.DB.prepare("CREATE INDEX IF NOT EXISTS idx_rate_limits_window ON gateway_rate_limits(window_start_epoch)").run();

  await env.DB.prepare(
    `CREATE TABLE IF NOT EXISTS model_quality_stats (
      model_id TEXT NOT NULL,
      scene_category TEXT NOT NULL,
      attempts INTEGER NOT NULL DEFAULT 0,
      passed_count INTEGER NOT NULL DEFAULT 0,
      total_qa_score REAL NOT NULL DEFAULT 0,
      total_billed_seconds REAL NOT NULL DEFAULT 0,
      total_cost_micros INTEGER NOT NULL DEFAULT 0,
      updated_at TEXT NOT NULL DEFAULT (datetime('now')),
      PRIMARY KEY (model_id, scene_category)
    )`
  ).run();
  await env.DB.prepare("CREATE INDEX IF NOT EXISTS idx_model_quality_category ON model_quality_stats(scene_category, passed_count DESC)").run();

  await env.DB.prepare(
    `CREATE TABLE IF NOT EXISTS model_quality_samples (
      job_id TEXT PRIMARY KEY,
      user_id TEXT NOT NULL,
      model_id TEXT NOT NULL,
      upstream_route TEXT,
      scene_category TEXT NOT NULL,
      passed INTEGER NOT NULL,
      qa_score REAL NOT NULL,
      billed_seconds REAL NOT NULL,
      cost_micros INTEGER NOT NULL,
      failure_reason TEXT,
      created_at TEXT NOT NULL DEFAULT (datetime('now')),
      updated_at TEXT NOT NULL DEFAULT (datetime('now'))
    )`
  ).run();
}

/** Auto-derived from the upgrade routine source (see `ensureSchemaUpgraded`). */
export const CURRENT_SCHEMA_VERSION = `auto-${fnv1a32(runAdditiveUpgrades.toString())}`;
