/**
 * Unified upstream fetch with a hard time-to-headers budget and an optional
 * per-upstream circuit breaker.
 *
 * Why: bare `fetch()` calls inherit no timeout, so a hung provider could pin a Worker
 * request for its whole lifetime and leave credit reservations stuck in `reserved`.
 *
 * - The timeout only covers the wait for response headers. Once headers arrive the
 *   timer is cleared, so SSE / streamed bodies keep flowing for as long as needed.
 * - A caller-supplied `signal` (client disconnect, outer deadline) is still honoured.
 * - The circuit breaker is opt-in via `circuitKey` and in-memory per isolate. It trips
 *   only on network errors, timeouts and 5xx — never on 4xx user/quota errors — and
 *   lets a single half-open probe through after the cooldown.
 */

export const UPSTREAM_TIMEOUTS = Object.freeze({
  webhook: 10_000,      // SMS / alert webhooks
  auth: 12_000,         // WeChat OAuth, Apple App Store Server API
  catalog: 15_000,      // provider /models listing
  poll: 30_000,         // async job status polls
  download: 60_000,     // fetching generated media bytes
  chat: 120_000,        // time-to-headers for chat completions (reasoning models)
  media: 180_000,       // synchronous image / video submit endpoints
});

export class UpstreamTimeoutError extends Error {
  constructor(message = "上游服务响应超时，请稍后重试。", timeoutMs = 0) {
    super(message);
    this.name = "UpstreamTimeoutError";
    this.code = "timeout";
    this.timeoutMs = timeoutMs;
  }
}

export class UpstreamCircuitOpenError extends Error {
  constructor(key, retryAfterMs) {
    super("上游服务暂时不可用（连续失败已自动熔断），请稍后重试。");
    this.name = "UpstreamCircuitOpenError";
    this.code = "circuit_open";
    this.circuitKey = key;
    this.retryAfterMs = retryAfterMs;
  }
}

export const CIRCUIT_DEFAULTS = Object.freeze({
  failureThreshold: 5,   // consecutive failures ...
  windowMs: 60_000,      // ... within this window trip the breaker
  cooldownMs: 30_000,    // open duration before one half-open probe is allowed
});

const circuits = new Map();

function circuitState(key) {
  let state = circuits.get(key);
  if (!state) {
    state = { failures: 0, firstFailureAt: 0, openedUntil: 0, probing: false };
    circuits.set(key, state);
  }
  return state;
}

/** Throws `UpstreamCircuitOpenError` while the breaker is open. Admits one half-open probe. */
export function assertUpstreamCircuitClosed(key, now = Date.now()) {
  if (!key) return;
  const state = circuits.get(key);
  if (!state || state.openedUntil === 0) return;
  if (now < state.openedUntil) {
    throw new UpstreamCircuitOpenError(key, state.openedUntil - now);
  }
  if (state.probing) {
    throw new UpstreamCircuitOpenError(key, CIRCUIT_DEFAULTS.cooldownMs);
  }
  state.probing = true; // half-open: let exactly one request test the upstream
}

export function recordUpstreamSuccess(key) {
  if (!key) return;
  circuits.delete(key);
}

export function recordUpstreamFailure(key, now = Date.now(), config = CIRCUIT_DEFAULTS) {
  if (!key) return;
  const state = circuitState(key);
  if (state.probing) {
    // Half-open probe failed: re-open immediately for another cooldown.
    state.probing = false;
    state.openedUntil = now + config.cooldownMs;
    return;
  }
  if (!state.firstFailureAt || now - state.firstFailureAt > config.windowMs) {
    state.failures = 0;
    state.firstFailureAt = now;
  }
  state.failures += 1;
  if (state.failures >= config.failureThreshold) {
    state.openedUntil = now + config.cooldownMs;
  }
}

export function upstreamCircuitSnapshot(key) {
  const state = circuits.get(key);
  if (!state) return { state: "closed", failures: 0 };
  if (state.openedUntil === 0) return { state: "closed", failures: state.failures };
  return { state: state.probing ? "half_open" : "open", failures: state.failures, openedUntil: state.openedUntil };
}

/** Test hook. */
export function resetUpstreamCircuits() {
  circuits.clear();
}

function isUpstreamFailureStatus(status) {
  return status >= 500 && status <= 599;
}

/**
 * `fetch` with a time-to-headers budget.
 * @param {string|URL|Request} url
 * @param {RequestInit} [options]
 * @param {number|{timeoutMs?: number, circuitKey?: string, timeoutMessage?: string}} [config]
 */
export async function fetchWithTimeout(url, options = {}, config = {}) {
  const { timeoutMs = UPSTREAM_TIMEOUTS.chat, circuitKey = "", timeoutMessage } =
    typeof config === "number" ? { timeoutMs: config } : (config || {});

  assertUpstreamCircuitClosed(circuitKey);

  const controller = new AbortController();
  const outer = options?.signal;
  let onOuterAbort;
  if (outer) {
    if (outer.aborted) controller.abort(outer.reason);
    else {
      onOuterAbort = () => controller.abort(outer.reason);
      outer.addEventListener("abort", onOuterAbort, { once: true });
    }
  }
  let timedOut = false;
  const timer = setTimeout(() => {
    timedOut = true;
    controller.abort("timeout");
  }, timeoutMs);

  try {
    const res = await fetch(url, { ...options, signal: controller.signal });
    if (circuitKey) {
      if (isUpstreamFailureStatus(res.status)) recordUpstreamFailure(circuitKey);
      else recordUpstreamSuccess(circuitKey);
    }
    return res;
  } catch (err) {
    if (timedOut) {
      recordUpstreamFailure(circuitKey);
      throw new UpstreamTimeoutError(timeoutMessage, timeoutMs);
    }
    // Caller-initiated aborts (client went away) are not upstream failures.
    if (!(outer && outer.aborted)) recordUpstreamFailure(circuitKey);
    throw err;
  } finally {
    clearTimeout(timer);
    if (outer && onOuterAbort) outer.removeEventListener("abort", onOuterAbort);
  }
}

/** Stable circuit key for an upstream URL: scheme + host (+ optional label). */
export function upstreamCircuitKey(url, label = "") {
  try {
    const u = new URL(String(url));
    return `${u.protocol}//${u.host}${label ? `#${label}` : ""}`;
  } catch {
    return label || "";
  }
}
