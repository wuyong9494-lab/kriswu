import fs from "node:fs";
import { DatabaseSync } from "node:sqlite";
import worker from "../src/index.js";

export const schemaSql = fs.readFileSync(new URL("../schema.sql", import.meta.url), "utf8");

function makeD1(sqlite) {
  return {
    prepare(sql) {
      let args = [];
      const stmtObj = {
        bind(...v) { args = v; return stmtObj; },
        async first() { return sqlite.prepare(sql).get(...args) ?? null; },
        async all() { return { results: sqlite.prepare(sql).all(...args) }; },
        async run() {
          const info = sqlite.prepare(sql).run(...args);
          return { success: true, meta: { changes: info.changes, last_row_id: info.lastInsertRowid } };
        },
        _execSync() {
          const info = sqlite.prepare(sql).run(...args);
          return { success: true, meta: { changes: info.changes, last_row_id: info.lastInsertRowid } };
        },
      };
      return stmtObj;
    },
    async batch(statements) {
      sqlite.exec("BEGIN IMMEDIATE");
      try {
        const out = [];
        for (const s of statements) out.push(s._execSync());
        sqlite.exec("COMMIT");
        return out;
      } catch (err) {
        try { sqlite.exec("ROLLBACK"); } catch {}
        throw err;
      }
    },
  };
}

export function makeEnv(sqlite, overrides = {}) {
  return {
    DB: makeD1(sqlite),
    ADMIN_SECRET: crypto.randomUUID(),
    AIHUBMIX_API_KEY: crypto.randomUUID(),
    AUTO_CREDIT_PAUSED: "false",
    ALLOW_APPLE_PRODUCTION_IAP: "true",
    ALLOW_APPLE_SANDBOX_TEST: "true",
    OPEN_ALL_MODELS: "true",
    ...overrides,
  };
}

export async function mediaFixture(t, exempt = false) {
  const sqlite = new DatabaseSync(":memory:");
  t.after(() => sqlite.close());
  sqlite.exec(schemaSql);
  const env = makeEnv(sqlite, { WELCOME_BALANCE_YUAN: "0" });
  const request = (path, key, token, body) => worker.fetch(new Request("https://gw.test" + path, {
    method: body ? "POST" : "GET",
    headers: { Authorization: "Bearer " + token, "Idempotency-Key": key, "Content-Type": "application/json" },
    body: JSON.stringify(body),
  }), env);
  const register = async () => (await request("/v1/account/register", "", "", { displayName: "媒体测试" })).json();
  const { userID, userToken } = await register();
  sqlite.prepare("UPDATE users SET balance_micros = 50000000, billing_exempt = ? WHERE id = ?").run(Number(exempt), userID);
  const post = (path, key, body) => request(path, key, userToken, body);
  const recover = (key, token = userToken) => request("/v1/videos/recovery", key, token);
  const account = () => request("/v1/account/me", "", userToken);
  return { sqlite, env, userID, userToken, post, recover, register, account };
}
