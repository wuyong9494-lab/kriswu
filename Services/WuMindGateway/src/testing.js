// Dashboard entry for the isolated Testing Worker only. No credentials are
// bundled. The production Wrangler entry continues to use src/index.js.
import gateway, { authenticateUser } from "./index.js";
import { handleDutyHours, pruneDutyHours } from "./duty-hours.js";
import { dutyHoursCoverPath, dutyHoursPage } from "./duty-hours-web.js";
import { coverPNG, legacyCoverPNG } from "./duty-hours-cover.js";
import { ensureSchemaUpgraded } from "./schema-upgrade.js";
import { pruneExpiredOperationalRows } from "./observability.js";

const origin = "https://wumind-bulling-gateway-test.wuyong9494.workers.dev";

// The registration role is client-supplied. It must never grant organizer access.
// IDs are enrolled out of band by the operator, never from an app request.
function hoursOrganizers(env) {
  if (typeof env.DUTY_HOURS_ADMIN_IDS !== "string") return null;
  const ids = env.DUTY_HOURS_ADMIN_IDS.split(",").map(s => s.trim());
  if (!ids.every(id => /^WM-[0-9]{6}$/.test(id))) return null;
  return new Set(ids);
}

// Only an explicit opt-in on the isolated Worker enables administrator proofs.
// An existing roster (including an invalid or empty one) always takes precedence.
function hoursPolicy(env, admins) {
  if (Object.hasOwn(env, "DUTY_HOURS_ADMIN_IDS")) return admins ? "enrolled-v1" : "unavailable";
  if (env.DUTY_HOURS_AUTH_MODE === "gateway-admin-v1" &&
      typeof env.ADMIN_SECRET === "string" && env.ADMIN_SECRET.trim().length >= 16) return "gateway-admin-v1";
  return "unavailable";
}

// The native client uses the credential already bound to this Testing origin.
// Never accept a global admin header, an app-supplied role, or a proof copied
// from a different user, request body or management operation.
async function verifiedHoursRequest(request, env, url) {
  const match = /^(\d{10})\.([0-9a-f]{64})$/.exec(request.headers.get("X-WuMind-Hours-Proof") || "");
  if (!match || Math.abs(Math.floor(Date.now()/1000) - Number(match[1])) > 90 ||
      url.search || !request.body || !/^application\/json(?:;|$)/i.test(request.headers.get("Content-Type") || "")) return null;
  const cap = url.pathname === "/v1/hours/enhance" ? 2097152 : url.pathname === "/v1/hours/create" ? 1572864 : 65536;
  const stream = request.body.getReader();
  const chunks = [];
  let size = 0;
  while (true) {
    const {done,value} = await stream.read();
    if (done) break;
    size += value.byteLength;
    if (size > cap) { await stream.cancel(); return null; }
    chunks.push(value);
  }
  const body = new Uint8Array(size);
  let offset = 0;
  for (const chunk of chunks) { body.set(chunk,offset); offset += chunk.byteLength; }
  const utf8 = new TextEncoder();
  const digest = async bytes => Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256",bytes)),
      n => n.toString(16).padStart(2,"0")).join("");
  const auth = request.headers.get("Authorization") || "";
  const input = ["wumind-hours-v1", match[1], "POST", origin + url.pathname,
    await digest(utf8.encode(auth)), await digest(body)].join("\n");
  const key = await crypto.subtle.importKey("raw", utf8.encode(env.ADMIN_SECRET.trim()),
    {name:"HMAC", hash:"SHA-256"}, false, ["verify"]);
  const tag = Uint8Array.from(match[2].match(/../g), s => parseInt(s,16));
  if (!await crypto.subtle.verify("HMAC", key, tag, utf8.encode(input))) return null;
  return new Request(url.toString(), {method:"POST", headers:{"Content-Type":"application/json"}, body});
}

function hoursResult(body, status = 200) {
  return Response.json(body, { status, headers: { "Cache-Control":"private, no-store",
    "Referrer-Policy":"no-referrer","X-Content-Type-Options":"nosniff" } });
}

export default {
  async fetch(request, env, ctx) {
    const url = new URL(request.url);
    if (url.origin !== origin) {
      return Response.json({ error: "Testing origin required" }, { status: 421 });
    }
    const path = url.pathname;
    const head = request.method === "HEAD";
    if (path === dutyHoursCoverPath || path === "/hours/cover-v1.png") {
      if (!head && request.method !== "GET") {
        return new Response(null, { status: 405, headers: { Allow: "GET, HEAD" } });
      }
      const image = head ? null : Uint8Array.from(atob(path === dutyHoursCoverPath ? coverPNG : legacyCoverPNG), c => c.charCodeAt(0));
      return new Response(image, { headers: {
        "Content-Type": "image/png",
        "Cache-Control": "public, max-age=31536000, immutable",
        "X-Content-Type-Options": "nosniff",
        "Referrer-Policy": "no-referrer",
      } });
    }
    if (!env.DB) {
      return Response.json({ error: "Testing database unavailable" }, { status: 503 });
    }
    // No production route, user prompt, AI provider or billing call on this path.
    if ((request.method === "GET" || head) && /^\/hours\/[a-f0-9]{32}\/?$/.test(path)) {
      return dutyHoursPage(origin, head);
    }
    if (path.startsWith("/v1/hours/")) {
      if (path === "/v1/hours/form" || path === "/v1/hours/submit") {
        return handleDutyHours(request, env, null);
      }
      const admins = hoursOrganizers(env);
      const policy = hoursPolicy(env, admins);
      if (path === "/v1/hours/ready" && request.method === "GET") {
        return hoursResult({ organizerPolicy: policy });
      }
      if (request.method !== "POST") return hoursResult({ error:"请使用 POST。" },405);
      if (request.headers.has("Origin") && request.headers.get("Origin") !== origin) {
        return hoursResult({ error:"请从值班 App 打开。" },403);
      }
      let user;
      try { user = await authenticateUser(request,env); }
      catch { return hoursResult({ error:"请稍后重新连接。" },503); }
      if (!user) return hoursResult({ error:"请重新登录。" },401);
      if (policy === "unavailable") return hoursResult({ error:"收表服务未配置，请联系管理员。" },503);
      if (!/^WM-[0-9]{6}$/.test(user.id) || (admins && !admins.has(user.id)) || user.registered_role === "externalUser" ||
          /^Bearer\s+wm_ext_/i.test(request.headers.get("Authorization") || "")) {
        return hoursResult({ error:"当前账号无收表权限。" },403);
      }
      if (policy === "gateway-admin-v1") {
        try { request = await verifiedHoursRequest(request,env,url); }
        catch { return hoursResult({ error:"暂时无法验证管理员身份。" },503); }
        if (!request) return hoursResult({ error:"请核对当前测试网关的管理员授权和设备时间。" },403);
      }
      if (path === "/v1/hours/access") return hoursResult({ organizer:true });
      return handleDutyHours(request, env, user.id);
    }
    return gateway.fetch(request, { ...env, ALLOW_APPLE_PRODUCTION_IAP: "false" }, ctx);
  },

  scheduled(event, env, ctx) {
    // Existing test crons retain TTL cleanup. Running upstream tasks on a
    // timer requires explicit opt-in on this test instance.
    if (env.WUMIND_TEST_SCHEDULES_ENABLED === "true") {
      ctx.waitUntil(pruneDutyHours(env));
      return gateway.scheduled(event, { ...env, ALLOW_APPLE_PRODUCTION_IAP: "false" }, ctx);
    }
    ctx.waitUntil(Promise.all([
      ensureSchemaUpgraded(env).then(() => pruneExpiredOperationalRows(env)),
      pruneDutyHours(env),
    ]));
  },
};
