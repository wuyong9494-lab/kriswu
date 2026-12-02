import assert from "node:assert/strict";
import test from "node:test";
import crypto from "node:crypto";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { DatabaseSync } from "node:sqlite";
import gateway from "../src/index.js";
import { ensureSchemaUpgraded } from "../src/schema-upgrade.js";
import { pruneExpiredOperationalRows } from "../src/observability.js";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const SCHEMA_SQL = fs.readFileSync(path.join(__dirname, "..", "schema.sql"), "utf8");

function createMockD1() {
  const sqlite = new DatabaseSync(":memory:");
  sqlite.exec(SCHEMA_SQL);

  function wrap(sql, params = []) {
    return {
      bind(...args) { return wrap(sql, args); },
      async first() { return sqlite.prepare(sql).get(...params) ?? null; },
      async all() { return { results: sqlite.prepare(sql).all(...params) }; },
      async run() {
        const info = sqlite.prepare(sql).run(...params);
        return { success: true, meta: { changes: Number(info.changes || 0) } };
      },
    };
  }
  return {
    sqlite,
    prepare(sql) { return wrap(sql, []); },
    async batch(stmts) {
      const out = [];
      for (const s of stmts) out.push(await s.run());
      return out;
    },
  };
}

function createStreamingMockR2() {
  const store = new Map();
  let streamPutCount = 0;
  return {
    supportsStreamingPut: true,
    get streamPutCount() { return streamPutCount; },
    store,
    async put(key, value, options = {}) {
      let bytes;
      if (value && typeof value.getReader === "function") {
        streamPutCount += 1;
        const reader = value.getReader();
        const parts = [];
        let total = 0;
        while (true) {
          const { done, value: chunk } = await reader.read();
          if (done) break;
          const u8 = chunk instanceof Uint8Array ? chunk : new Uint8Array(chunk);
          parts.push(u8);
          total += u8.byteLength;
        }
        bytes = new Uint8Array(total);
        let off = 0;
        for (const p of parts) { bytes.set(p, off); off += p.byteLength; }
      } else if (value instanceof Uint8Array) {
        bytes = new Uint8Array(value);
      } else {
        bytes = new Uint8Array(value);
      }
      store.set(key, { bytes, options });
      return { key, size: bytes.byteLength };
    },
    async get(key) {
      const hit = store.get(key);
      if (!hit) return null;
      return {
        body: hit.bytes,
        httpMetadata: hit.options?.httpMetadata || {},
        async arrayBuffer() { return hit.bytes.buffer.slice(hit.bytes.byteOffset, hit.bytes.byteOffset + hit.bytes.byteLength); },
      };
    },
    async delete(key) { store.delete(key); },
  };
}

class MockDigestStream extends WritableStream {
  constructor(algo = "SHA-256") {
    const hash = crypto.createHash(algo.toLowerCase().replace("-", ""));
    let resolveDigest;
    const digestPromise = new Promise((res) => { resolveDigest = res; });
    super({
      write(chunk) {
        hash.update(chunk instanceof Uint8Array ? chunk : new Uint8Array(chunk));
      },
      close() {
        const buf = hash.digest();
        resolveDigest(buf.buffer.slice(buf.byteOffset, buf.byteOffset + buf.byteLength));
      },
    });
    this.digest = digestPromise;
  }
}

class MockFixedLengthStream extends TransformStream {
  constructor(expectedLength) {
    let total = 0;
    super({
      transform(chunk, controller) {
        const u8 = chunk instanceof Uint8Array ? chunk : new Uint8Array(chunk);
        total += u8.byteLength;
        controller.enqueue(u8);
      },
      flush() {
        if (total !== expectedLength) {
          throw new Error(`Expected ${expectedLength} bytes, got ${total}`);
        }
      },
    });
  }
}

async function registerUser(env, name = "Tester") {
  const res = await gateway.fetch(
    new Request("https://gw.test/v1/account/register", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ displayName: name }),
    }),
    env,
    { waitUntil() {} }
  );
  assert.equal(res.status, 200);
  return await res.json();
}

test("Voucher redemption blocks brute-force guessing after 8 failures with HTTP 429", async () => {
  const db = createMockD1();
  const env = { DB: db, ADMIN_SECRET: "adm", AUTO_CREDIT_PAUSED: "true", ALLOW_APPLE_PRODUCTION_IAP: "false" };
  const user = await registerUser(env, "BruteTester");

  for (let i = 0; i < 8; i++) {
    const r = await gateway.fetch(
      new Request("https://gw.test/v1/account/redeem", {
        method: "POST",
        headers: { "Content-Type": "application/json", Authorization: `Bearer ${user.userToken}` },
        body: JSON.stringify({ code: `BAD-CODE-${i}` }),
      }),
      env,
      { waitUntil() {} }
    );
    assert.equal(r.status, 404);
  }

  const blocked = await gateway.fetch(
    new Request("https://gw.test/v1/account/redeem", {
      method: "POST",
      headers: { "Content-Type": "application/json", Authorization: `Bearer ${user.userToken}` },
      body: JSON.stringify({ code: "BAD-CODE-9" }),
    }),
    env,
    { waitUntil() {} }
  );
  assert.equal(blocked.status, 429);
  const body = await blocked.json();
  assert.equal(body.code, "voucher_rate_limited");
});

test("SMS OTP endpoint enforces per-IP rate limit across rotating phone numbers", async () => {
  const db = createMockD1();
  const env = {
    DB: db,
    ADMIN_SECRET: "adm",
    AUTH_TEST_MODE: "true",
    AUTH_PEPPER: "pepper-test",
    AUTO_CREDIT_PAUSED: "true",
    ALLOW_APPLE_PRODUCTION_IAP: "false",
  };

  for (let i = 0; i < 10; i++) {
    const phone = `138001380${String(i).padStart(2, "0")}`;
    const res = await gateway.fetch(
      new Request("https://gw.test/v1/auth/sms/send", {
        method: "POST",
        headers: { "Content-Type": "application/json", "CF-Connecting-IP": "203.0.113.42" },
        body: JSON.stringify({ phone }),
      }),
      env,
      { waitUntil() {} }
    );
    assert.equal(res.status, 200, `Expected phone #${i} to succeed`);
  }

  // 11th distinct phone from the same IP must be blocked with 429 sms_ip_rate_limited
  const flooded = await gateway.fetch(
    new Request("https://gw.test/v1/auth/sms/send", {
      method: "POST",
      headers: { "Content-Type": "application/json", "CF-Connecting-IP": "203.0.113.42" },
      body: JSON.stringify({ phone: "13800138099" }),
    }),
    env,
    { waitUntil() {} }
  );
  assert.equal(flooded.status, 429);
  const body = await flooded.json();
  assert.equal(body.code, "sms_ip_rate_limited");
});

test("Client telemetry rejects oversized (>8KB) payloads with 413 and rate-limits spam with 429", async () => {
  const db = createMockD1();
  const env = { DB: db, ADMIN_SECRET: "adm", AUTO_CREDIT_PAUSED: "true", ALLOW_APPLE_PRODUCTION_IAP: "false" };
  const user = await registerUser(env, "TelSpammer");

  const hugeRes = await gateway.fetch(
    new Request("https://gw.test/v1/telemetry/client", {
      method: "POST",
      headers: { "Content-Type": "application/json", Authorization: `Bearer ${user.userToken}` },
      body: JSON.stringify({ appVersion: "1.2", buildNumber: "723", junk: "A".repeat(10_000) }),
    }),
    env,
    { waitUntil() {} }
  );
  assert.equal(hugeRes.status, 413);

  for (let i = 0; i < 20; i++) {
    const okRes = await gateway.fetch(
      new Request("https://gw.test/v1/telemetry/client", {
        method: "POST",
        headers: { "Content-Type": "application/json", Authorization: `Bearer ${user.userToken}` },
        body: JSON.stringify({ appVersion: "1.2", buildNumber: "723", hangCount: 0 }),
      }),
      env,
      { waitUntil() {} }
    );
    assert.equal(okRes.status, 200);
  }

  const throttled = await gateway.fetch(
    new Request("https://gw.test/v1/telemetry/client", {
      method: "POST",
      headers: { "Content-Type": "application/json", Authorization: `Bearer ${user.userToken}` },
      body: JSON.stringify({ appVersion: "1.2", buildNumber: "723", hangCount: 0 }),
    }),
    env,
    { waitUntil() {} }
  );
  assert.equal(throttled.status, 429);
});

test("R2 work asset upload uses zero-RAM streaming path, rejects >maxBytes early, and aborts oversized chunked streams", async () => {
  const db = createMockD1();
  const r2 = createStreamingMockR2();
  const env = {
    DB: db,
    WORKS_BUCKET: r2,
    ADMIN_SECRET: "adm",
    R2_MAX_ASSET_BYTES_OVERRIDE: 4096,
    __TEST_DIGEST_STREAM_CTOR: MockDigestStream,
    __TEST_FIXED_LENGTH_STREAM_CTOR: MockFixedLengthStream,
    AUTO_CREDIT_PAUSED: "true",
    ALLOW_APPLE_PRODUCTION_IAP: "false",
  };
  const user = await registerUser(env, "StreamUploader");

  // Create work metadata first
  const createRes = await gateway.fetch(
    new Request("https://gw.test/v1/works", {
      method: "POST",
      headers: { "Content-Type": "application/json", Authorization: `Bearer ${user.userToken}` },
      body: JSON.stringify({ id: "work-stream-1", workType: "video", title: "Streaming Video", prompt: "test" }),
    }),
    env,
    { waitUntil() {} }
  );
  assert.equal(createRes.status, 200);

  // 1. Oversized Content-Length rejected immediately with 413 before reading body
  const tooBigHeader = await gateway.fetch(
    new Request("https://gw.test/v1/works/work-stream-1/asset", {
      method: "PUT",
      headers: {
        Authorization: `Bearer ${user.userToken}`,
        "Content-Type": "video/mp4",
        "Content-Length": "999999",
      },
      body: new Uint8Array([1, 2, 3]),
    }),
    env,
    { waitUntil() {} }
  );
  assert.equal(tooBigHeader.status, 413);
  assert.equal(r2.streamPutCount, 0);

  // 2. Valid stream with Content-Length uses zero-RAM streaming put + SHA-256 DigestStream
  const payload = new Uint8Array(2048);
  for (let i = 0; i < payload.length; i++) payload[i] = i % 251;
  const expectedSHA = crypto.createHash("sha256").update(payload).digest("hex");

  const streamBody = new ReadableStream({
    start(controller) {
      controller.enqueue(payload.subarray(0, 1024));
      controller.enqueue(payload.subarray(1024));
      controller.close();
    },
  });
  const okStreamRes = await gateway.fetch(
    new Request("https://gw.test/v1/works/work-stream-1/asset", {
      method: "PUT",
      headers: {
        Authorization: `Bearer ${user.userToken}`,
        "Content-Type": "video/mp4",
        "Content-Length": String(payload.byteLength),
      },
      body: streamBody,
      duplex: "half",
    }),
    env,
    { waitUntil() {} }
  );
  assert.equal(okStreamRes.status, 200);
  const okBody = await okStreamRes.json();
  assert.equal(okBody.sizeBytes, 2048);
  assert.equal(okBody.sha256, expectedSHA);
  assert.equal(r2.streamPutCount, 1, "Must use streaming R2 put rather than arrayBuffer()");

  // 3. Oversized chunked stream (no Content-Length) aborts mid-stream with 413
  const bigChunked = new ReadableStream({
    start(controller) {
      controller.enqueue(new Uint8Array(2500));
      controller.enqueue(new Uint8Array(2500));
      controller.close();
    },
  });
  const chunkedOversize = await gateway.fetch(
    new Request("https://gw.test/v1/works/work-stream-1/asset", {
      method: "PUT",
      headers: {
        Authorization: `Bearer ${user.userToken}`,
        "Content-Type": "video/mp4",
      },
      body: bigChunked,
      duplex: "half",
    }),
    env,
    { waitUntil() {} }
  );
  assert.equal(chunkedOversize.status, 413);
});

test("pruneExpiredOperationalRows removes stale operational rows while keeping fresh records", async () => {
  const db = createMockD1();
  const env = { DB: db, ADMIN_SECRET: "adm" };
  await ensureSchemaUpgraded(env);

  const nowEpoch = Math.floor(Date.now() / 1000);
  await db.prepare(
    "INSERT INTO gateway_rate_limits (bucket_key, count, window_start_epoch) VALUES ('old_bucket', 5, ?), ('fresh_bucket', 2, ?)"
  ).bind(nowEpoch - 200_000, nowEpoch - 10).run();
  await db.prepare(
    "INSERT INTO client_telemetry_events (id, user_id, app_version, build_number, created_at) VALUES ('old_t', 'u1', '1.2', '700', datetime('now', '-120 days')), ('new_t', 'u1', '1.2', '723', datetime('now'))"
  ).run();

  const { pruned } = await pruneExpiredOperationalRows(env, { nowEpoch });
  assert.equal(pruned.rateLimits, 1);
  assert.equal(pruned.telemetry, 1);

  const remRates = await db.prepare("SELECT bucket_key FROM gateway_rate_limits").all();
  assert.deepEqual(remRates.results.map((r) => r.bucket_key), ["fresh_bucket"]);
  const remTel = await db.prepare("SELECT id FROM client_telemetry_events").all();
  assert.deepEqual(remTel.results.map((r) => r.id), ["new_t"]);
});

// ---------------------------------------------------------------------------
// Batch F1: cold-start schema fast path (1 SELECT instead of 30+ PRAGMA/CREATE)
// ---------------------------------------------------------------------------

/** A brand-new D1 binding object over the SAME sqlite file == a fresh Worker isolate. */
function countingIsolateBinding(sqlite) {
  const statements = [];
  function wrap(sql, params = []) {
    return {
      bind(...args) { return wrap(sql, args); },
      async first() { statements.push(sql); return sqlite.prepare(sql).get(...params) ?? null; },
      async all() { statements.push(sql); return { results: sqlite.prepare(sql).all(...params) }; },
      async run() {
        statements.push(sql);
        const info = sqlite.prepare(sql).run(...params);
        return { success: true, meta: { changes: Number(info.changes || 0) } };
      },
    };
  }
  return { statements, prepare(sql) { return wrap(sql, []); } };
}

test("schema upgrade stamps config.schema_version and fresh isolates need exactly one SELECT", async () => {
  const { CURRENT_SCHEMA_VERSION, SCHEMA_VERSION_CONFIG_KEY } = await import("../src/schema-upgrade.js");
  const db = createMockD1();

  const cold = countingIsolateBinding(db.sqlite);
  await ensureSchemaUpgraded({ DB: cold });
  assert.ok(cold.statements.length > 20, `first upgrade should run the full additive plan (ran ${cold.statements.length})`);
  const stamp = db.sqlite.prepare("SELECT value FROM config WHERE key = ?").get(SCHEMA_VERSION_CONFIG_KEY);
  assert.equal(stamp?.value, CURRENT_SCHEMA_VERSION);
  assert.match(CURRENT_SCHEMA_VERSION, /^auto-[0-9a-f]{8}$/);

  const warm = countingIsolateBinding(db.sqlite);
  await ensureSchemaUpgraded({ DB: warm });
  assert.equal(warm.statements.length, 1, `already-upgraded DB must cost one round-trip, got: ${warm.statements.join(" | ")}`);
  assert.match(warm.statements[0], /^SELECT value FROM config/);
  assert.ok(!warm.statements.some((sql) => /PRAGMA|CREATE|ALTER/i.test(sql)));

  // Same isolate again: zero round-trips.
  await ensureSchemaUpgraded({ DB: warm });
  assert.equal(warm.statements.length, 1);
});

test("schema upgrade re-runs when the stamp is stale and dedupes concurrent cold requests", async () => {
  const { CURRENT_SCHEMA_VERSION, SCHEMA_VERSION_CONFIG_KEY } = await import("../src/schema-upgrade.js");
  const db = createMockD1();
  await ensureSchemaUpgraded({ DB: countingIsolateBinding(db.sqlite) });
  db.sqlite.prepare("UPDATE config SET value = 'auto-00000000' WHERE key = ?").run(SCHEMA_VERSION_CONFIG_KEY);

  const isolate = countingIsolateBinding(db.sqlite);
  const env = { DB: isolate };
  await Promise.all([ensureSchemaUpgraded(env), ensureSchemaUpgraded(env), ensureSchemaUpgraded(env)]);
  const selects = isolate.statements.filter((sql) => /^SELECT value FROM config/.test(sql));
  assert.equal(selects.length, 1, "concurrent cold requests in one isolate must share a single upgrade");
  assert.ok(isolate.statements.some((sql) => /PRAGMA table_info/.test(sql)), "stale stamp must trigger the additive upgrade");
  const stamp = db.sqlite.prepare("SELECT value FROM config WHERE key = ?").get(SCHEMA_VERSION_CONFIG_KEY);
  assert.equal(stamp?.value, CURRENT_SCHEMA_VERSION);
});
