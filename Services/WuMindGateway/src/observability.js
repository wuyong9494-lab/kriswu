import { AUDIO_REPLAY_SECONDS } from "./project-budget.js";
import { fetchWithTimeout as upstreamFetch, UPSTREAM_TIMEOUTS } from "./upstream-fetch.js";
/**
 * WUMIND Gateway Observability, Tier Coverage Contract, Webhook Alerting,
 * Client MetricKit Telemetry Ingestion, and Daily Billing Ledger Reconciliation.
 */

const MICROS_PER_YUAN = 1_000_000;
const REQUIRED_PRODUCT_TIERS = ["fast", "reasoning", "vision", "image", "video"];

function microsToYuan(micros) {
  return Math.round((Number(micros || 0) / MICROS_PER_YUAN) * 10000) / 10000;
}

/**
 * Classifies verified public callable models into 5 user-facing capability tiers so
 * both the Admin console and iOS client share a single authoritative capability contract.
 */
export function summarizeCatalogTierCoverage(models = []) {
  const buckets = {
    fast: [],
    reasoning: [],
    vision: [],
    image: [],
    video: [],
  };

  for (const m of models || []) {
    if (!m || m.enabled === false || m.deprecated === true) continue;
    const caps = Array.isArray(m.capabilities) ? m.capabilities : [];
    const params = m.supportedParams || {};
    const id = String(m.id || "");
    const lower = id.toLowerCase();

    if (caps.includes("chat")) {
      if (m.supportsThinking || lower.includes("reasoner") || lower.includes("thinking") || lower.includes("r1")) {
        buckets.reasoning.push(id);
      } else {
        buckets.fast.push(id);
      }
      if (params.supportsVision === true) {
        buckets.vision.push(id);
      }
    }
    if (caps.includes("text_to_image") || caps.includes("image_edit")) {
      buckets.image.push(id);
    }
    if (caps.includes("video")) {
      buckets.video.push(id);
    }
  }

  const coveredTiers = REQUIRED_PRODUCT_TIERS.filter((t) => buckets[t].length > 0);
  const missingTiers = REQUIRED_PRODUCT_TIERS.filter((t) => buckets[t].length === 0);
  const recommendedByTier = {};
  for (const tier of REQUIRED_PRODUCT_TIERS) {
    recommendedByTier[tier] = buckets[tier][0] || null;
  }

  return {
    capabilitySource: "gateway_verified",
    coveredTiers,
    missingTiers,
    recommendedByTier,
    counts: {
      fast: buckets.fast.length,
      reasoning: buckets.reasoning.length,
      vision: buckets.vision.length,
      image: buckets.image.length,
      video: buckets.video.length,
    },
  };
}

const TELEMETRY_MAX_BODY_BYTES = 8_192;

/**
 * Fixed-window D1 rate limiter shared across Cloudflare Worker isolates.
 * Safe for auth/OTP, voucher brute-force protection, and telemetry ingestion.
 */
export async function consumeRateLimit(env, { bucketKey, limit, windowSeconds, nowEpoch = Math.floor(Date.now() / 1000) }) {
  const key = String(bucketKey || "").slice(0, 160);
  const maxAllowed = Math.max(1, Number(limit || 1));
  const winSec = Math.max(1, Number(windowSeconds || 60));

  const row = await env.DB.prepare(
    "SELECT count, window_start_epoch FROM gateway_rate_limits WHERE bucket_key = ?"
  ).bind(key).first();

  if (!row || nowEpoch - Number(row.window_start_epoch || 0) >= winSec) {
    await env.DB.prepare(
      `INSERT INTO gateway_rate_limits (bucket_key, count, window_start_epoch, updated_at)
       VALUES (?, 1, ?, datetime('now'))
       ON CONFLICT(bucket_key) DO UPDATE SET
         count = 1,
         window_start_epoch = excluded.window_start_epoch,
         updated_at = datetime('now')`
    ).bind(key, nowEpoch).run();
    return { allowed: true, count: 1, remaining: Math.max(0, maxAllowed - 1), retryAfterSeconds: 0 };
  }

  const currentCount = Number(row.count || 0);
  const retryAfterSeconds = Math.max(1, winSec - (nowEpoch - Number(row.window_start_epoch || 0)));
  if (currentCount >= maxAllowed) {
    return { allowed: false, count: currentCount, remaining: 0, retryAfterSeconds };
  }

  const nextCount = currentCount + 1;
  await env.DB.prepare(
    "UPDATE gateway_rate_limits SET count = count + 1, updated_at = datetime('now') WHERE bucket_key = ?"
  ).bind(key).run();
  return { allowed: true, count: nextCount, remaining: Math.max(0, maxAllowed - nextCount), retryAfterSeconds: 0 };
}

/**
 * Reads current rate-limit bucket without incrementing (used to block already-locked voucher brute force before DB query).
 */
export async function peekRateLimit(env, { bucketKey, limit, windowSeconds, nowEpoch = Math.floor(Date.now() / 1000) }) {
  const key = String(bucketKey || "").slice(0, 160);
  const maxAllowed = Math.max(1, Number(limit || 1));
  const winSec = Math.max(1, Number(windowSeconds || 60));
  const row = await env.DB.prepare(
    "SELECT count, window_start_epoch FROM gateway_rate_limits WHERE bucket_key = ?"
  ).bind(key).first();
  if (!row || nowEpoch - Number(row.window_start_epoch || 0) >= winSec) {
    return { allowed: true, count: 0, retryAfterSeconds: 0 };
  }
  const currentCount = Number(row.count || 0);
  const retryAfterSeconds = Math.max(1, winSec - (nowEpoch - Number(row.window_start_epoch || 0)));
  return { allowed: currentCount < maxAllowed, count: currentCount, retryAfterSeconds };
}

/**
 * Periodic TTL pruning called by scheduled Cron so operational D1 tables never grow unboundedly.
 */
export async function pruneExpiredOperationalRows(env, { nowEpoch = Math.floor(Date.now() / 1000) } = {}) {
  if (!env?.DB) return { pruned: {} };
  const results = {};
  const runDelete = async (label, sql, ...binds) => {
    try {
      const res = await env.DB.prepare(sql).bind(...binds).run();
      results[label] = Number(res?.meta?.changes || 0);
    } catch {
      results[label] = 0;
    }
  };
  await runDelete("smsCodes", "DELETE FROM sms_verification_codes WHERE expires_epoch < ?", nowEpoch - 3600);
  await runDelete("rateLimits", "DELETE FROM gateway_rate_limits WHERE window_start_epoch < ?", nowEpoch - 86400);
  await runDelete("telemetry", "DELETE FROM client_telemetry_events WHERE created_at < datetime('now', '-90 days')");
  await runDelete("alerts", "DELETE FROM gateway_alerts_log WHERE last_emitted_epoch < ?", nowEpoch - 90 * 86400);
  await runDelete("scheduleRuns", "DELETE FROM schedule_runs WHERE executed_at < datetime('now', '-60 days')");
  await runDelete("audioPayloads",
    "UPDATE credit_reservations SET response_json=NULL WHERE kind IN ('audio_tts','audio_stt') AND response_json IS NOT NULL AND (settled_at IS NULL OR settled_at <= datetime(?, 'unixepoch'))",
    nowEpoch - AUDIO_REPLAY_SECONDS
  );
  // The project total must never decrease when the normal cache retention
  // period ends. Keep compact reservation rows and drop the response only.
  await runDelete("projectPayloads",
    "UPDATE credit_reservations SET response_json=NULL WHERE project_id IS NOT NULL AND response_json IS NOT NULL AND status != 'reserved' AND expires_epoch < ?",
    nowEpoch - 30 * 86400
  );
  await runDelete(
    "settledReservations",
    "DELETE FROM credit_reservations WHERE status != 'reserved' AND project_id IS NULL AND expires_epoch < ?",
    nowEpoch - 30 * 86400
  );
  return { pruned: results };
}

/**
 * Ingests anonymized Apple MetricKit / client runtime health summaries
 * (hang counts, max hang ms, crash count, peak memory MB, launch latency).
 * Requires authenticated user session, enforces 8 KB payload limit and per-user rate limit,
 * and strictly rejects PII-bearing or oversized payloads.
 */
export async function handleClientTelemetryIngest(request, env, { json, authenticateUser }) {
  const user = await authenticateUser(request, env).catch(() => null);
  if (!user) {
    return json({ error: "未授权，遥测上报需要有效登录会话。", code: "telemetry_unauthorized" }, 401);
  }

  const contentLength = Number(request.headers.get("Content-Length") || 0);
  if (Number.isFinite(contentLength) && contentLength > TELEMETRY_MAX_BODY_BYTES) {
    return json({ error: "遥测请求体过大。", code: "telemetry_payload_too_large" }, 413);
  }

  const rawText = await request.text();
  if (new TextEncoder().encode(rawText).byteLength > TELEMETRY_MAX_BODY_BYTES) {
    return json({ error: "遥测请求体过大。", code: "telemetry_payload_too_large" }, 413);
  }

  let body;
  try {
    body = JSON.parse(rawText);
  } catch {
    return json({ error: "遥测请求体必须是合法 JSON。" }, 400);
  }
  if (!body || typeof body !== "object") {
    return json({ error: "遥测请求体无效。" }, 400);
  }

  const rate = await consumeRateLimit(env, {
    bucketKey: `telemetry:${user.id}`,
    limit: 20,
    windowSeconds: 3600,
  });
  if (!rate.allowed) {
    return json(
      { error: "遥测上报过于频繁，请稍后再试。", code: "telemetry_rate_limited", retryAfterSeconds: rate.retryAfterSeconds },
      429
    );
  }

  const appVersion = String(body.appVersion || "").trim().slice(0, 32);
  const buildNumber = String(body.buildNumber || "").trim().slice(0, 32);
  const osVersion = String(body.osVersion || "").trim().slice(0, 32);
  const deviceClass = String(body.deviceClass || "iOS").trim().slice(0, 32);
  const kind = String(body.kind || "metrickit_summary").trim().slice(0, 48);

  if (!appVersion || !buildNumber) {
    return json({ error: "缺少 appVersion 或 buildNumber。" }, 400);
  }

  const clampInt = (v, maxVal) => {
    const n = Number(v);
    if (!Number.isFinite(n) || n < 0) return 0;
    return Math.min(Math.round(n), maxVal);
  };

  const hangCount = clampInt(body.hangCount, 10_000);
  const maxHangMs = clampInt(body.maxHangMs, 600_000);
  const crashCount = clampInt(body.crashCount, 1_000);
  const peakMemoryMB = clampInt(body.peakMemoryMB, 65_536);
  const launchP50Ms = clampInt(body.launchP50Ms, 120_000);
  const eventID = `tel_${Date.now().toString(36)}_${Math.random().toString(36).slice(2, 10)}`;

  await env.DB.prepare(
    `INSERT INTO client_telemetry_events
       (id, user_id, app_version, build_number, os_version, device_class, kind, hang_count, max_hang_ms, crash_count, peak_memory_mb, launch_p50_ms)
     VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`
  )
    .bind(
      eventID,
      user.id,
      appVersion,
      buildNumber,
      osVersion,
      deviceClass,
      kind,
      hangCount,
      maxHangMs,
      crashCount,
      peakMemoryMB,
      launchP50Ms
    )
    .run();

  return json({ ok: true, id: eventID });
}

/**
 * Computes global and per-account accounting invariants across production & sandbox ledgers:
 *  - Detects negative balances (e.g. post-refund clawback drift requiring review)
 *  - Detects expired un-released credit reservations
 *  - Verifies sum(users.balance_micros + users.reserved_micros) vs sum(total_recharged - total_spent)
 */
export async function computeLedgerReconciliationReport(env) {
  const nowEpoch = Math.floor(Date.now() / 1000);
  const [globalUsers, negativeUsers, staleReservations, ledgerSums, iapRevocations] = await Promise.all([
    env.DB.prepare(
      `SELECT COUNT(*) AS user_count,
              COALESCE(SUM(balance_micros), 0) AS sum_balance,
              COALESCE(SUM(reserved_micros), 0) AS sum_reserved,
              COALESCE(SUM(total_recharged_micros), 0) AS sum_recharged,
              COALESCE(SUM(total_spent_micros), 0) AS sum_spent,
              COALESCE(SUM(sandbox_balance_micros), 0) AS sum_sandbox_balance
       FROM users`
    ).first(),
    env.DB.prepare(
      `SELECT id, balance_micros, reserved_micros, total_recharged_micros, total_spent_micros
       FROM users
       WHERE balance_micros < 0 OR reserved_micros < 0
       LIMIT 50`
    ).all(),
    env.DB.prepare(
      `SELECT COUNT(*) AS cnt, COALESCE(SUM(reserved_micros), 0) AS stuck_micros
       FROM credit_reservations
       WHERE status = 'reserved' AND expires_epoch < ?`
    )
      .bind(nowEpoch)
      .first(),
    env.DB.prepare(
      `SELECT environment,
              COUNT(*) AS entries,
              COALESCE(SUM(CASE WHEN cost_micros < 0 THEN -cost_micros ELSE 0 END), 0) AS credited_micros,
              COALESCE(SUM(CASE WHEN cost_micros > 0 THEN cost_micros ELSE 0 END), 0) AS debited_micros
       FROM ledger
       GROUP BY environment`
    ).all(),
    env.DB.prepare(
      `SELECT COUNT(*) AS cnt, COALESCE(SUM(cost_micros), 0) AS revoked_micros
       FROM ledger
       WHERE kind IN ('apple_iap_refund', 'apple_iap_revoke')`
    ).first(),
  ]);

  const sumBalance = Number(globalUsers?.sum_balance || 0);
  const sumReserved = Number(globalUsers?.sum_reserved || 0);
  const sumRecharged = Number(globalUsers?.sum_recharged || 0);
  const sumSpent = Number(globalUsers?.sum_spent || 0);
  const expectedNetMicros = sumRecharged - sumSpent;
  const observedHoldingMicros = sumBalance + sumReserved;
  const driftMicros = observedHoldingMicros - expectedNetMicros;

  const negativeRows = (negativeUsers.results || []).map((r) => ({
    userID: r.id,
    balanceYuan: microsToYuan(r.balance_micros),
    reservedYuan: microsToYuan(r.reserved_micros),
  }));
  const staleCount = Number(staleReservations?.cnt || 0);
  const staleMicros = Number(staleReservations?.stuck_micros || 0);

  const issues = [];
  if (driftMicros !== 0) {
    issues.push(`总账偏差 ${microsToYuan(driftMicros)} 元（持仓 ${microsToYuan(observedHoldingMicros)} vs 净入账 ${microsToYuan(expectedNetMicros)}）`);
  }
  if (negativeRows.length > 0) {
    issues.push(`发现 ${negativeRows.length} 个负余额或负预占账户，请复核退款冲正记录`);
  }
  if (staleCount > 0) {
    issues.push(`发现 ${staleCount} 笔已过期未释放的预占（共 ${microsToYuan(staleMicros)} 元）`);
  }

  return {
    checkedAt: new Date().toISOString(),
    status: issues.length === 0 ? "balanced" : "drift_detected",
    userCount: Number(globalUsers?.user_count || 0),
    production: {
      totalRechargedYuan: microsToYuan(sumRecharged),
      totalSpentYuan: microsToYuan(sumSpent),
      expectedNetYuan: microsToYuan(expectedNetMicros),
      observedBalanceYuan: microsToYuan(sumBalance),
      observedReservedYuan: microsToYuan(sumReserved),
      driftMicros,
      driftYuan: microsToYuan(driftMicros),
    },
    sandbox: {
      totalBalanceYuan: microsToYuan(globalUsers?.sum_sandbox_balance || 0),
    },
    staleReservations: {
      count: staleCount,
      stuckYuan: microsToYuan(staleMicros),
    },
    iapRevocations: {
      count: Number(iapRevocations?.cnt || 0),
      revokedYuan: microsToYuan(iapRevocations?.revoked_micros || 0),
    },
    ledgerByEnvironment: (ledgerSums.results || []).map((row) => ({
      environment: row.environment || "production",
      entries: Number(row.entries || 0),
      creditedYuan: microsToYuan(row.credited_micros),
      debitedYuan: microsToYuan(row.debited_micros),
    })),
    negativeAccounts: negativeRows,
    issues,
  };
}

/**
 * Evaluates active operational alert conditions and optionally emits deduplicated
 * alerts to `env.ALERT_WEBHOOK_URL` (Feishu / WeCom / Slack / custom webhook).
 */
export async function evaluateAndEmitGatewayAlerts(env, { models = [], reconciliation = null } = {}) {
  const alerts = [];
  const tierCoverage = summarizeCatalogTierCoverage(models);

  if (tierCoverage.missingTiers.length > 0) {
    alerts.push({
      key: `missing_tiers_${tierCoverage.missingTiers.join("_")}`,
      severity: tierCoverage.coveredTiers.length === 0 ? "critical" : "warning",
      title: "内置模型能力分层不完整",
      detail: `缺失分层：${tierCoverage.missingTiers.join("、")}（已覆盖：${tierCoverage.coveredTiers.join("、") || "无"}）`,
    });
  }

  const recon = reconciliation || (await computeLedgerReconciliationReport(env));
  if (recon.status !== "balanced") {
    alerts.push({
      key: "billing_ledger_drift",
      severity: "critical",
      title: "计费总账对账异常",
      detail: recon.issues.join("；"),
    });
  }

  const crashRow = await env.DB.prepare(
    `SELECT COALESCE(SUM(crash_count), 0) AS crashes, COALESCE(SUM(hang_count), 0) AS hangs, MAX(max_hang_ms) AS worst_hang
     FROM client_telemetry_events
     WHERE created_at >= datetime('now', '-1 day')`
  ).first();
  const crashes24h = Number(crashRow?.crashes || 0);
  const hangs24h = Number(crashRow?.hangs || 0);
  if (crashes24h >= Number(env.CLIENT_CRASH_ALERT_THRESHOLD || 5)) {
    alerts.push({
      key: "client_crash_spike_24h",
      severity: "warning",
      title: "24 小时客户端崩溃数偏高",
      detail: `最近 24 小时上报崩溃 ${crashes24h} 次、卡顿 ${hangs24h} 次（最长卡顿 ${Number(crashRow?.worst_hang || 0)}ms）。`,
    });
  }

  const webhookURL = String(env.ALERT_WEBHOOK_URL || "").trim();
  const cooldownSec = Math.max(60, Number(env.ALERT_COOLDOWN_SECONDS || 3600));
  const nowEpoch = Math.floor(Date.now() / 1000);
  const dispatched = [];

  for (const alert of alerts) {
    const prev = await env.DB.prepare(
      "SELECT last_emitted_epoch FROM gateway_alerts_log WHERE alert_key = ?"
    )
      .bind(alert.key)
      .first();
    const lastEmitted = Number(prev?.last_emitted_epoch || 0);
    if (nowEpoch - lastEmitted < cooldownSec) continue;

    let webhookSent = false;
    if (webhookURL) {
      try {
        const resp = await upstreamFetch(webhookURL, {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify({
            service: "wumind-billing-gateway",
            emittedAt: new Date().toISOString(),
            ...alert,
          }),
        }, { timeoutMs: UPSTREAM_TIMEOUTS.webhook, circuitKey: "alert-webhook" });
        webhookSent = resp.ok;
      } catch {
        webhookSent = false;
      }
    }

    await env.DB.prepare(
      `INSERT INTO gateway_alerts_log (alert_key, severity, title, detail, last_emitted_epoch, webhook_sent)
       VALUES (?, ?, ?, ?, ?, ?)
       ON CONFLICT(alert_key) DO UPDATE SET
         severity = excluded.severity,
         title = excluded.title,
         detail = excluded.detail,
         last_emitted_epoch = excluded.last_emitted_epoch,
         webhook_sent = excluded.webhook_sent`
    )
      .bind(alert.key, alert.severity, alert.title, alert.detail, nowEpoch, webhookSent ? 1 : 0)
      .run();

    dispatched.push({ ...alert, webhookSent });
  }

  return { alerts, dispatched, tierCoverage, reconciliation: recon };
}

export async function handleAdminObservability(request, env, { json, verifyAdminSecret, getPublicCallableModels, loadCommercialConfig, parseAIHubMixAllowlist }) {
  if (!(await verifyAdminSecret(request, env))) {
    return json({ error: "管理员密钥无效。" }, 401);
  }
  const config = await loadCommercialConfig(env);
  const callableModels = await getPublicCallableModels(env, config.pricing, parseAIHubMixAllowlist);
  const [tierCoverage, reconciliation, telemetrySummary] = await Promise.all([
    Promise.resolve(summarizeCatalogTierCoverage(callableModels)),
    computeLedgerReconciliationReport(env),
    env.DB.prepare(
      `SELECT COUNT(*) AS samples,
              COALESCE(SUM(crash_count), 0) AS total_crashes,
              COALESCE(SUM(hang_count), 0) AS total_hangs,
              COALESCE(MAX(max_hang_ms), 0) AS max_hang_ms,
              COALESCE(MAX(peak_memory_mb), 0) AS peak_memory_mb
       FROM client_telemetry_events
       WHERE created_at >= datetime('now', '-7 days')`
    ).first(),
  ]);

  return json({
    ok: true,
    checkedAt: new Date().toISOString(),
    alertWebhookConfigured: Boolean(String(env.ALERT_WEBHOOK_URL || "").trim()),
    tierCoverage,
    reconciliation,
    clientTelemetry7d: {
      samples: Number(telemetrySummary?.samples || 0),
      totalCrashes: Number(telemetrySummary?.total_crashes || 0),
      totalHangs: Number(telemetrySummary?.total_hangs || 0),
      maxHangMs: Number(telemetrySummary?.max_hang_ms || 0),
      peakMemoryMB: Number(telemetrySummary?.peak_memory_mb || 0),
    },
  });
}

export async function handleAdminBillingReconcileReport(request, env, { json, verifyAdminSecret }) {
  if (!(await verifyAdminSecret(request, env))) {
    return json({ error: "管理员密钥无效。" }, 401);
  }
  const report = await computeLedgerReconciliationReport(env);
  return json({ ok: true, ...report });
}
