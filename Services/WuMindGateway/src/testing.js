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
      if (path === "/v1/hours/ready" && request.method === "GET") {
        return hoursResult({ organizerPolicy: admins ? "enrolled-v1" : "unavailable" });
      }
      if (request.method !== "POST") return hoursResult({ error:"请使用 POST。" },405);
      if (request.headers.has("Origin") && request.headers.get("Origin") !== origin) {
        return hoursResult({ error:"请从值班 App 打开。" },403);
      }
      let user;
      try { user = await authenticateUser(request,env); }
      catch { return hoursResult({ error:"请稍后重新连接。" },503); }
      if (!user) return hoursResult({ error:"请重新登录。" },401);
      if (!admins) return hoursResult({ error:"收表服务未配置，请联系管理员。" },503);
      if (!admins.has(user.id) || user.registered_role === "externalUser" ||
          /^Bearer\s+wm_ext_/i.test(request.headers.get("Authorization") || "")) {
        return hoursResult({ error:"当前账号无收表权限。" },403);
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
