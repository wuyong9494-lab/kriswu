// Dashboard entry for the isolated Testing Worker only. No credentials are
// bundled. The production Wrangler entry continues to use src/index.js.
import gateway from "./index.js";
import { ensureSchemaUpgraded } from "./schema-upgrade.js";
import { pruneExpiredOperationalRows } from "./observability.js";

const origin = "https://wumind-bulling-gateway-test.wuyong9494.workers.dev";

export default {
  async fetch(request, env, ctx) {
    if (new URL(request.url).origin !== origin) {
      return Response.json({ error: "Testing origin required" }, { status: 421 });
    }
    if (!env.DB) {
      return Response.json({ error: "Testing database unavailable" }, { status: 503 });
    }
    return gateway.fetch(request, { ...env, ALLOW_APPLE_PRODUCTION_IAP: "false" }, ctx);
  },

  scheduled(event, env, ctx) {
    // Existing test crons retain TTL cleanup. Running upstream tasks on a
    // timer requires explicit opt-in on this test instance.
    if (env.WUMIND_TEST_SCHEDULES_ENABLED === "true") {
      return gateway.scheduled(event, { ...env, ALLOW_APPLE_PRODUCTION_IAP: "false" }, ctx);
    }
    ctx.waitUntil(ensureSchemaUpgraded(env).then(() => pruneExpiredOperationalRows(env)));
  },
};
