// Dashboard entry for the isolated Testing Worker only. No credentials are
// bundled. The production Wrangler entry continues to use src/index.js.
import gateway, { authenticateUser } from "./index.js";
import { transferNotice, movedPage, relocate, checkReceiver } from "./duty-hours-transfer.js";
import { handleDutyHours, pruneDutyHours } from "./duty-hours.js";
import { dutyHoursCoverPath, dutyHoursPage } from "./duty-hours-web.js";
import { coverPNG, legacyCoverPNG } from "./duty-hours-cover.js";
import { ensureSchemaUpgraded } from "./schema-upgrade.js";
import { pruneExpiredOperationalRows } from "./observability.js";

const origin = "https://wumind-bulling-gateway-test.wuyong9494.workers.dev";
const utf8 = new TextEncoder();
const wxActions = new Set(["create", "enhance", "status", "extend", "return", "close", "delete"]);
const wxCurve = { name: "ECDSA", namedCurve: "P-256" };

async function sha256Hex(bytes) {
  return Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256", bytes)),
    n => n.toString(16).padStart(2, "0")).join("");
}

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

async function readHoursBody(request, cap) {
  if (Number(request.headers.get("Content-Length")) > cap) return null;
  let reader, byteStream = true;
  try {
    reader = request.body.getReader({ mode: "byob" });
  } catch {
    byteStream = false;
    reader = request.body.getReader();
  }
  const chunks = [];
  let size = 0;
  while (true) {
    // Byte streams read only the remaining budget. At the limit a single
    // sentinel distinguishes EOF from overflow and never enters the payload.
    const {done,value} = byteStream
      ? await reader.read(new Uint8Array(Math.min(16384, cap - size || 1)))
      : await reader.read();
    if (done) break;
    if (!value.byteLength) continue;
    size += value.byteLength;
    if (size > cap) { await reader.cancel(); return null; }
    chunks.push(value);
  }
  const body = new Uint8Array(size);
  let offset = 0;
  for (const chunk of chunks) { body.set(chunk,offset); offset += chunk.byteLength; }
  return body;
}

// The native client uses the credential already bound to this Testing origin.
// Never accept a global admin header, an app-supplied role, or a proof copied
// from a different user, request body or management operation.
async function verifiedHoursRequest(request, env, url) {
  const match = /^(\d{10})\.([0-9a-f]{64})$/.exec(request.headers.get("X-WuMind-Hours-Proof") || "");
  if (!match || Math.abs(Math.floor(Date.now()/1000) - Number(match[1])) > 90 ||
      url.search || !request.body || !/^application\/json(?:;|$)/i.test(request.headers.get("Content-Type") || "")) return null;
  const cap = url.pathname === "/v1/hours/enhance" ? 2097152 : url.pathname === "/v1/hours/create" ? 1572864 : 65536;
  const body = await readHoursBody(request, cap);
  if (!body) return null;
  const auth = request.headers.get("Authorization") || "";
  const input = ["wumind-hours-v1", match[1], "POST", origin + url.pathname,
    await sha256Hex(utf8.encode(auth)), await sha256Hex(body)].join("\n");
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

function base64(bytes) {
  return btoa(String.fromCharCode(...new Uint8Array(bytes)));
}

function base64url(bytes) {
  return base64(bytes).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

async function wxSigningKey(env, extractable) {
  const encoded = env.DUTY_HOURS_SIGNING_KEY_V1;
  if (typeof encoded !== "string" || !encoded.length) throw new Error("Missing signing key");
  const der = Uint8Array.from(atob(encoded), ch => ch.charCodeAt(0));
  if (base64(der) !== encoded) throw new Error("Invalid signing key encoding");
  return crypto.subtle.importKey("pkcs8", der, wxCurve, extractable, ["sign"]);
}

async function wxIssuer(env) {
  try {
    const key = await wxSigningKey(env, true);
    const { kty, crv, x, y } = await crypto.subtle.exportKey("jwk", key);
    const pub = await crypto.subtle.importKey("jwk", { kty, crv, x, y }, wxCurve, true, ["verify"]);
    return hoursResult({ publicKey: base64(await crypto.subtle.exportKey("spki", pub)) });
  } catch {
    return hoursResult({ error: "收表授权暂不可用，请联系管理员。" }, 503);
  }
}

async function wxGrant(request, env, userID) {
  if (!request.body || !/^application\/json(?:;|$)/i.test(request.headers.get("Content-Type") || "")) {
    return hoursResult({ error: "请发送 JSON 授权请求。" }, 400);
  }
  let input;
  try {
    const body = await readHoursBody(request, 512);
    if (!body) return hoursResult({ error: "授权请求过大。" }, 413);
    input = JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(body));
  } catch {
    return hoursResult({ error: "授权请求格式无效。" }, 400);
  }
  if (!input || typeof input !== "object" || Object.keys(input).length !== 3 || !wxActions.has(input.action) ||
      typeof input.id !== "string" || !/^[0-9a-f]{32}$/.test(input.id) ||
      typeof input.digest !== "string" || !/^[0-9a-f]{64}$/.test(input.digest)) {
    return hoursResult({ error: "授权参数无效。" }, 400);
  }
  try {
    const owner = await wxOwner(userID);
    return hoursResult({grant:await signedOperation(env,owner,input)});
  } catch {
    return hoursResult({ error: "收表授权暂不可用，请联系管理员。" }, 503);
  }
}

const wxOwner = userID => sha256Hex(utf8.encode("hours-wx-collect:" + userID));
async function signedOperation(env, owner, {action,id,digest}) {
  const key = await wxSigningKey(env, false);
  const iat = Math.floor(Date.now() / 1000);
  const payload = base64url(utf8.encode(JSON.stringify({
    v: 1, aud: "hours-wx-collect", owner, action, id, digest, iat, exp: iat + 90,
  })));
  const signature = await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, key, utf8.encode(payload));
  return payload + "." + base64url(signature);
}

// Transfer is never in wxActions. Only sign bytes captured from this owner's
// fenced D1 rows, never an application-supplied body or snapshot digest.
function transferSigner(env,owner) {
  return async(id,bytes)=>{
    const digest=await sha256Hex(bytes);
    const grant=await signedOperation(env,owner,{action:"transfer",id,digest});
    return {grant,digest};
  };
}
async function moveTask(env, userID, task) {
  const owner=await wxOwner(userID);
  return relocate(env.DB,userID,task,owner,transferSigner(env,owner));
}

async function moveRequest(request,env,userID) {
  if (request.headers.has("Origin") || !request.body || new URL(request.url).search ||
      !/^application\/json(?:;|$)/i.test(request.headers.get("Content-Type")||""))
    return hoursResult({error:"请从值班 App 打开。"},403);
  let input;
  try {
    input=JSON.parse(new TextDecoder("utf-8",{fatal:true}).decode(await readHoursBody(request,256)));
    if (!input || input.format!==2 || Object.keys(input).length!==2 || !input.id) throw new Error();
  } catch {return hoursResult({error:"请从原任务重新打开。"},400);}
  try {
    const {status,...body}=await moveTask(env,userID,input.id);
    return hoursResult(body,status || 200);
  } catch {return hoursResult({error:"迁移尚未核对完成。原记录保留，请稍后重试。"},503);}
}

// Short-lived, exact-request commitments for this one Testing cutover. No
// account, token or stored content appears in code, results or request URLs.
// This handler is removed with the migration job, before App distribution.
async function transferJob(request, env) {
  const denied=()=>hoursResult({error:"Unavailable"},403);
  if (request.method!=="POST" || request.headers.has("Origin") || !request.body ||
      new URL(request.url).search || Date.now()>=1798551776000) return denied();
  let phase="request";
  try {
    const bytes=await readHoursBody(request,256);
    if (!bytes) return denied();
    const fingerprint=await sha256Hex(bytes);
    const preview=fingerprint==="66ef07f64d1e73d41e5f61e33d5d11cd03a30abd0c1de2171ecb09121e526c32";
    if (!preview && fingerprint!=="38b68419617743fe652647b640bf30473daa55940290222621ce8cb7f5f437d8") return denied();
    const {user}=JSON.parse(new TextDecoder().decode(bytes));
    const enrolled=hoursOrganizers(env);
    if (enrolled?.size!==1 || !enrolled.has(user)) return denied();
    const db=env.DB;
    phase="policy";
    const profile=await db.prepare("SELECT registered_role FROM users WHERE id=?").bind(user).first();
    if (!profile || profile.registered_role==="externalUser") return denied();
    phase="inventory";
    const has=async name=>!!await db.prepare("SELECT 1 FROM sqlite_master WHERE type='table' AND name=?").bind(name).first();
    if (!await has("duty_hours_tasks")) return hoursResult({total:0});
    const states=await has("duty_hours_transfer");
    const rows=(await db.prepare(`SELECT t.id,t.deadline,${states?"f.state":"NULL"} AS state,
      COUNT(m.ref) AS members,SUM(CASE WHEN m.submitted>0 THEN 1 ELSE 0 END) AS submitted,
      SUM(CASE WHEN m.returned=1 THEN 1 ELSE 0 END) AS returned
      FROM duty_hours_tasks t JOIN duty_hours_members m ON m.task=t.id
      ${states?"LEFT JOIN duty_hours_transfer f ON f.task=t.id":""}
      WHERE t.owner=? AND t.signature IS NOT NULL AND t.deadline>unixepoch()-2592000
      GROUP BY t.id ORDER BY t.id LIMIT 25`).bind(user).all()).results;
    const total=rows.length;
    if (total>24) return denied();
    const summary={total,complete:rows.filter(r=>r.state==="done").length};
    for (const k of ["members","submitted","returned"]) summary[k]=rows.reduce((sum,r)=>sum+r[k],0);
    if (!total || total===summary.complete) return hoursResult(summary);
    if (preview) {
      phase="probe";
      try { await checkReceiver(transferSigner(env,await wxOwner(user))); summary.reachable=true; }
      catch(e) {
        summary.reachable=false;
        if (/^HTTP [0-9]{3}$/.test(e?.message)) summary.problem=Number(e.message.slice(-3));
        else if (e?.name==="TypeError") summary.problem=900;
        else if (e?.name==="TimeoutError") summary.problem=901;
        else if (e?.name==="NotSupportedError") summary.problem=902;
        else summary.problem=903;
      }
    } else {
      phase="migration";
      const item=rows.find(r=>r.state!=="done");
      const result=await moveTask(env,user,item.id);
      if(result.migrated)summary.complete++;
      else summary.problem=result.status;
    }
    return hoursResult(summary);
  } catch {return hoursResult({phase},503);}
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
    if (path === "/v1/hours/wx-issuer") {
      if (request.method !== "GET") return hoursResult({ error: "请使用 GET。" }, 405);
      return wxIssuer(env);
    }
    if (!env.DB) {
      return Response.json({ error: "Testing database unavailable" }, { status: 503 });
    }
    // No production route, user prompt, AI provider or billing call on this path.
    if ((request.method === "GET" || head) && /^\/hours\/[a-f0-9]{32}\/?$/.test(path)) {
      if (env.DUTY_HOURS_SIGNING_KEY_V1) {
        try {
          const notice=await transferNotice(env.DB,path.split("/")[2],null);
          if (notice) return movedPage(notice,head);
        } catch { /* The API will also check the fence before accepting any write. */ }
      }
      return dutyHoursPage(origin, head);
    }
    if (path === "/v1/hours/test-transfer-job") return transferJob(request,env);
    if (path.startsWith("/v1/hours/")) {
      if (path === "/v1/hours/form" || path === "/v1/hours/submit") {
        return handleDutyHours(request, env, null, transferNotice);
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
      if (path === "/v1/hours/relocate") {
        if (policy !== "enrolled-v1") return hoursResult({error:"请使用登记的收表账号。"},403);
        return moveRequest(request,env,user.id);
      }
      if (path === "/v1/hours/wx-grant") {
        if (policy !== "enrolled-v1") return hoursResult({ error: "当前账号未登记收表权限。" }, 403);
        return wxGrant(request, env, user.id);
      }
      if (policy === "gateway-admin-v1") {
        try { request = await verifiedHoursRequest(request,env,url); }
        catch { return hoursResult({ error:"暂时无法验证管理员身份。" },503); }
        if (!request) return hoursResult({ error:"请核对当前测试网关的管理员授权和设备时间。" },403);
      }
      if (path === "/v1/hours/access") return hoursResult({ organizer:true });
      return handleDutyHours(request, env, user.id, transferNotice);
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
