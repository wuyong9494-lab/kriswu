import assert from "node:assert/strict";
import test from "node:test";
import {
  fetchWithTimeout,
  UpstreamTimeoutError,
  UpstreamCircuitOpenError,
  CIRCUIT_DEFAULTS,
  UPSTREAM_TIMEOUTS,
  assertUpstreamCircuitClosed,
  recordUpstreamFailure,
  recordUpstreamSuccess,
  resetUpstreamCircuits,
  upstreamCircuitSnapshot,
  upstreamCircuitKey,
} from "../src/upstream-fetch.js";

function withFetch(impl, fn) {
  const original = globalThis.fetch;
  globalThis.fetch = impl;
  return Promise.resolve()
    .then(fn)
    .finally(() => { globalThis.fetch = original; });
}

/** A fetch that never resolves until its signal aborts. */
function hangingFetch(_url, init = {}) {
  return new Promise((_resolve, reject) => {
    init.signal?.addEventListener("abort", () => {
      const err = new Error("aborted");
      err.name = "AbortError";
      reject(err);
    }, { once: true });
  });
}

test("timeout aborts a hung upstream with a typed, user-safe error", async () => {
  resetUpstreamCircuits();
  await withFetch(hangingFetch, async () => {
    const started = Date.now();
    await assert.rejects(
      fetchWithTimeout("https://upstream.example/v1/chat", { method: "POST" }, 40),
      (err) => err instanceof UpstreamTimeoutError && err.code === "timeout" && err.timeoutMs === 40,
    );
    assert.ok(Date.now() - started < 1_000);
  });
});

test("timer is cleared once headers arrive so streamed bodies are never cut off", async () => {
  resetUpstreamCircuits();
  let seenSignal;
  await withFetch(async (_url, init) => {
    seenSignal = init.signal;
    return new Response("ok", { status: 200 });
  }, async () => {
    const res = await fetchWithTimeout("https://upstream.example/stream", {}, 30);
    await new Promise((r) => setTimeout(r, 80));
    assert.equal(seenSignal.aborted, false, "signal must not abort after headers were received");
    assert.equal(await res.text(), "ok");
  });
});

test("caller abort signal is honoured and does not count as an upstream failure", async () => {
  resetUpstreamCircuits();
  const key = "caller-abort";
  await withFetch(hangingFetch, async () => {
    const outer = new AbortController();
    const pending = fetchWithTimeout("https://upstream.example", { signal: outer.signal }, { timeoutMs: 5_000, circuitKey: key });
    outer.abort("client_gone");
    await assert.rejects(pending, (err) => err.name === "AbortError");
  });
  assert.equal(upstreamCircuitSnapshot(key).failures, 0);
});

test("circuit breaker opens after consecutive 5xx/timeouts, never on 4xx, then half-opens", async () => {
  resetUpstreamCircuits();
  const key = upstreamCircuitKey("https://sms.example/hook?x=1", "sms");
  assert.equal(key, "https://sms.example#sms");

  // 4xx user/quota errors never trip the breaker.
  await withFetch(async () => new Response("bad", { status: 429 }), async () => {
    for (let i = 0; i < CIRCUIT_DEFAULTS.failureThreshold + 2; i += 1) {
      const res = await fetchWithTimeout("https://sms.example/hook", {}, { timeoutMs: 1_000, circuitKey: key });
      assert.equal(res.status, 429);
    }
  });
  assert.equal(upstreamCircuitSnapshot(key).state, "closed");

  let calls = 0;
  await withFetch(async () => { calls += 1; return new Response("down", { status: 503 }); }, async () => {
    for (let i = 0; i < CIRCUIT_DEFAULTS.failureThreshold; i += 1) {
      await fetchWithTimeout("https://sms.example/hook", {}, { timeoutMs: 1_000, circuitKey: key });
    }
    assert.equal(upstreamCircuitSnapshot(key).state, "open");
    await assert.rejects(
      fetchWithTimeout("https://sms.example/hook", {}, { timeoutMs: 1_000, circuitKey: key }),
      (err) => err instanceof UpstreamCircuitOpenError && err.code === "circuit_open" && err.retryAfterMs > 0,
    );
    assert.equal(calls, CIRCUIT_DEFAULTS.failureThreshold, "open breaker must fail fast without hitting upstream");
  });

  // After cooldown exactly one half-open probe is admitted.
  const later = Date.now() + CIRCUIT_DEFAULTS.cooldownMs + 1;
  assertUpstreamCircuitClosed(key, later);
  assert.equal(upstreamCircuitSnapshot(key).state, "half_open");
  assert.throws(() => assertUpstreamCircuitClosed(key, later), UpstreamCircuitOpenError);

  // Failed probe re-opens; successful probe closes.
  recordUpstreamFailure(key, later);
  assert.equal(upstreamCircuitSnapshot(key).state, "open");
  const evenLater = later + CIRCUIT_DEFAULTS.cooldownMs + 1;
  assertUpstreamCircuitClosed(key, evenLater);
  recordUpstreamSuccess(key);
  assert.equal(upstreamCircuitSnapshot(key).state, "closed");
});

test("failures spread beyond the sliding window do not trip the breaker", () => {
  resetUpstreamCircuits();
  const key = "slow-flaky";
  let t = 1_000_000;
  for (let i = 0; i < CIRCUIT_DEFAULTS.failureThreshold * 2; i += 1) {
    recordUpstreamFailure(key, t);
    t += CIRCUIT_DEFAULTS.windowMs / 2 + 1;
    if ((i + 1) % 2 === 0) t += CIRCUIT_DEFAULTS.windowMs;
  }
  assert.equal(upstreamCircuitSnapshot(key).state, "closed");
});

test("no circuit key means timeout-only behaviour (chat/media never fast-fail globally)", async () => {
  resetUpstreamCircuits();
  await withFetch(async () => new Response("x", { status: 500 }), async () => {
    for (let i = 0; i < CIRCUIT_DEFAULTS.failureThreshold * 2; i += 1) {
      const res = await fetchWithTimeout("https://chat.example/v1/chat/completions", {}, UPSTREAM_TIMEOUTS.chat);
      assert.equal(res.status, 500);
    }
  });
});

test("timeout budgets are ordered sensibly", () => {
  assert.ok(UPSTREAM_TIMEOUTS.webhook <= UPSTREAM_TIMEOUTS.auth);
  assert.ok(UPSTREAM_TIMEOUTS.poll < UPSTREAM_TIMEOUTS.download);
  assert.ok(UPSTREAM_TIMEOUTS.chat < UPSTREAM_TIMEOUTS.media);
  assert.ok(Object.isFrozen(UPSTREAM_TIMEOUTS));
});
