import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import test from "node:test";
import { DatabaseSync } from "node:sqlite";

import worker from "../src/index.js";
import {
  encryptOfficialCredentials,
  decryptOfficialCredentials,
  maskSecret,
  validateHttpsOrigin,
} from "../src/official-video-providers.js";

const SCHEMA_SQL = fs.readFileSync(path.resolve(import.meta.dirname, "../schema.sql"), "utf8");

function makeDB(sqlite) {
  const mkStmt = (sql, bound = []) => ({
    bind: (...args) => mkStmt(sql, args),
    first: async () => sqlite.prepare(sql).get(...bound) ?? null,
    all: async () => ({ results: sqlite.prepare(sql).all(...bound) }),
    run: async () => {
      const info = sqlite.prepare(sql).run(...bound);
      return { success: true, meta: { changes: info.changes, last_row_id: info.lastInsertRowid } };
    },
  });
  return {
    prepare: (sql) => mkStmt(sql),
    batch: async (stmts) => {
      const out = [];
      sqlite.exec("BEGIN");
      try {
        for (const s of stmts) out.push(await s.run());
        sqlite.exec("COMMIT");
      } catch (err) {
        sqlite.exec("ROLLBACK");
        throw err;
      }
      return out;
    },
    exec: async (sql) => {
      sqlite.exec(sql);
      return { count: 1 };
    },
  };
}

test("official credential AES-GCM round-trip, masking, and HTTPS validation", async () => {
  const secret = "adm_secret_test_value_999";
  const cipher = await encryptOfficialCredentials({ KLING_ACCESS_KEY: "ak_demo_123456" }, secret);
  assert.ok(cipher.startsWith("v1."));
  assert.ok(!cipher.includes("ak_demo_123456"));
  const decoded = await decryptOfficialCredentials(cipher, secret);
  assert.equal(decoded.KLING_ACCESS_KEY, "ak_demo_123456");

  assert.equal(maskSecret(""), "");
  assert.equal(maskSecret("abc"), "••••");
  assert.equal(maskSecret("sk-1234567890abcd"), "sk-••••abcd");

  assert.equal(validateHttpsOrigin("https://api.klingai.com/").ok, true);
  assert.equal(validateHttpsOrigin("http://api.klingai.com").ok, false);
  assert.equal(validateHttpsOrigin("https://127.0.0.1:8080").ok, false);
  assert.equal(validateHttpsOrigin("https://localhost/api").ok, false);
});

test("admin official-providers routes encrypt secrets at rest, return masked views, and live-update capabilities", async () => {
  const sqlite = new DatabaseSync(":memory:");
  sqlite.exec(SCHEMA_SQL);
  const env = {
    DB: makeDB(sqlite),
    ADMIN_SECRET: "super-strong-admin-secret",
    AIHUBMIX_API_KEY: "sk-aihubmix-demo",
  };
  const ctx = { waitUntil: () => {} };
  const adminHeaders = {
    "Content-Type": "application/json",
    "X-WuMind-Admin-Secret": env.ADMIN_SECRET,
  };

  const call = async (method, urlPath, body = undefined, headers = {}) => {
    const req = new Request(`https://gateway.test${urlPath}`, {
      method,
      headers,
      body: body !== undefined ? JSON.stringify(body) : undefined,
    });
    const res = await worker.fetch(req, env, ctx);
    const data = await res.json();
    return { status: res.status, data };
  };

  // 1. Unauthorized checks
  assert.equal((await call("GET", "/v1/admin/official-providers")).status, 401);
  assert.equal((await call("PUT", "/v1/admin/official-providers", { kling: { accessKey: "x" } })).status, 401);
  assert.equal((await call("POST", "/v1/admin/official-providers/test", { provider: "kling" })).status, 401);

  // 2. Reject insecure baseURL
  const badUrl = await call("PUT", "/v1/admin/official-providers", {
    kling: { accessKey: "ak_1", secretKey: "sk_1", baseURL: "http://127.0.0.1" },
  }, adminHeaders);
  assert.equal(badUrl.status, 400);

  // 3. Save Kling + Ark + Volcengine Visual
  const saved = await call("PUT", "/v1/admin/official-providers", {
    kling: { accessKey: "KLING_AK_12345678", secretKey: "KLING_SK_87654321", baseURL: "https://api.klingai.com" },
    ark: { apiKey: "ARK_KEY_ABCDEFGH1234", defaultModel: "ep-20261224-seedance", baseURL: "https://ark.cn-beijing.volces.com" },
    volcengineVisual: { accessKey: "AKLT1234567890", secretKey: "VOLC_SK_0987654321", endpointID: "ep-jimeng-1", region: "cn-north-1" },
  }, adminHeaders);
  assert.equal(saved.status, 200);
  assert.equal(saved.data.providers.kling.configured, true);
  assert.equal(saved.data.providers.kling.source, "app_admin");
  assert.equal(saved.data.providers.kling.accessKeyMasked, "KLI••••5678");
  assert.equal(saved.data.providers.ark.configured, true);
  assert.equal(saved.data.providers.ark.defaultModel, "ep-20261224-seedance");
  assert.equal(saved.data.providers.volcengineVisual.configured, true);
  assert.equal(saved.data.capabilities.officialChannels.klingDirect, true);
  assert.equal(saved.data.capabilities.officialChannels.volcengineArkDirect, true);
  assert.equal(saved.data.capabilities.officialChannels.volcengineVisualDirect, true);

  // 4. Verify raw secrets are NEVER stored in plaintext in D1
  const row = sqlite.prepare("SELECT value FROM config WHERE key = 'official_video_credentials_enc'").get();
  assert.ok(row?.value?.startsWith("v1."));
  assert.ok(!row.value.includes("KLING_SK_87654321"));
  assert.ok(!row.value.includes("ARK_KEY_ABCDEFGH1234"));
  assert.ok(!row.value.includes("VOLC_SK_0987654321"));

  // 5. Verify /v1/public/capabilities immediately reflects saved credentials
  const caps = await call("GET", "/v1/public/capabilities");
  assert.equal(caps.status, 200);
  assert.equal(caps.data.officialChannels.klingDirect, true);
  assert.equal(caps.data.officialChannels.volcengineArkDirect, true);
  assert.equal(caps.data.officialChannels.volcengineVisualDirect, true);

  // 6. Verify clearProvider works cleanly
  const cleared = await call("PUT", "/v1/admin/official-providers", { clearProvider: "kling" }, adminHeaders);
  assert.equal(cleared.status, 200);
  assert.equal(cleared.data.providers.kling.configured, false);
  assert.equal(cleared.data.providers.ark.configured, true);
  assert.equal(cleared.data.capabilities.officialChannels.klingDirect, false);

  // 7. Verify new 2026 single KLING_API_KEY saves with authMode=api_key, Beijing default, and no plaintext in D1
  const savedSingle = await call("PUT", "/v1/admin/official-providers", {
    kling: { apiKey: "kling_live_single_key_987654" },
  }, adminHeaders);
  assert.equal(savedSingle.status, 200);
  assert.equal(savedSingle.data.providers.kling.configured, true);
  assert.equal(savedSingle.data.providers.kling.authMode, "api_key");
  assert.equal(savedSingle.data.providers.kling.apiKeyMasked, "kli••••7654");
  assert.equal(savedSingle.data.providers.kling.baseURL, "https://api-beijing.klingai.com");
  const row2 = sqlite.prepare("SELECT value FROM config WHERE key = 'official_video_credentials_enc'").get();
  assert.ok(!row2.value.includes("kling_live_single_key_987654"));
});
