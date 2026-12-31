// Dashboard entry for the isolated Testing Worker only. No credentials are
// bundled. The production Wrangler entry continues to use src/index.js.
import gateway, { authenticateUser } from "./index.js";
import { testingDirectory } from "./testing-catalog.js";
import { transferNotice, movedPage, relocate } from "./duty-hours-transfer.js";
import { handleDutyHours, pruneDutyHours } from "./duty-hours.js";
import { dutyHoursCoverPath, dutyHoursPage } from "./duty-hours-web.js";
import { coverPNG, legacyCoverPNG } from "./duty-hours-cover.js";
import { ensureSchemaUpgraded } from "./schema-upgrade.js";
import { peekRateLimit, pruneExpiredOperationalRows } from "./observability.js";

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
  // Optional single-account addition. Never replace or bypass the primary roster.
  const extra = env.DUTY_HOURS_EXTRA_ORGANIZER;
  if (typeof extra === "string" && /^WM-[0-9]{6}$/.test(extra)) ids.push(extra);
  return new Set(ids);
}

// Only an explicit opt-in on the isolated Worker enables administrator proofs.
// An existing roster (including an invalid or empty one) always takes precedence.
function hoursPolicy(env, admins) {
  if (Object.hasOwn(env, "DUTY_HOURS_ADMIN_IDS") || Object.hasOwn(env, "DUTY_HOURS_EXTRA_ORGANIZER")) return admins ? "enrolled-v1" : "unavailable";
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

async function wxPublicKey(env) {
  const key = await wxSigningKey(env, true);
  const { kty, crv, x, y } = await crypto.subtle.exportKey("jwk", key);
  return crypto.subtle.importKey("jwk", { kty, crv, x, y }, wxCurve, true, ["verify"]);
}

async function wxIssuer(env) {
  try {
    const pub = await wxPublicKey(env);
    return hoursResult({ publicKey: base64(await crypto.subtle.exportKey("spki", pub)) });
  } catch {
    return hoursResult({ error: "收表授权暂不可用，请联系管理员。" }, 503);
  }
}

// Testing only. A duty login cannot select a wallet, transfer legacy tasks,
// issue a WeChat grant directly, or authenticate to any other gateway API.
const dutyAudience = "hours-duty-admin";
const dutyLifetime = 1800;
const dutySignature = { name: "ECDSA", hash: "SHA-256" };
const hex32 = value => typeof value === "string" && /^[0-9a-f]{64}$/.test(value);

function dutyVerifier(env, policy) {
  if (policy !== "enrolled-v1" || typeof env.DUTY_HOURS_ROLE_VERIFIER_V1 !== "string") return null;
  try {
    const config = JSON.parse(env.DUTY_HOURS_ROLE_VERIFIER_V1);
    return config && Object.keys(config).length === 2 && hex32(config.digest) &&
      typeof config.salt === "string" && config.salt.trim() && utf8.encode(config.salt).length <= 256
      ? config : null;
  } catch { return null; }
}

// Include the current verifier only in the signed bytes (never in the token).
// Rotation invalidates active sessions. The prefix cannot be a WeChat grant.
function dutySignedBytes(segment, verifier) {
  return utf8.encode(["ha1", origin, verifier.digest, verifier.salt, segment].join("\n"));
}

async function checkDutyProof(proof, verifier) {
  const salt = utf8.encode(verifier.salt);
  const input = new Uint8Array(32 + salt.length);
  input.set(Uint8Array.from(proof.match(/../g), pair => parseInt(pair,16)));
  input.set(salt,32);
  const actual = new Uint8Array(await crypto.subtle.digest("SHA-256", input));
  const expected = Uint8Array.from(verifier.digest.match(/../g), pair => parseInt(pair,16));
  if (crypto.subtle.timingSafeEqual) return crypto.subtle.timingSafeEqual(actual, expected);
  let mismatch = 0;
  for (let i = 0; i < expected.length; i++) mismatch |= actual[i] ^ expected[i];
  return mismatch === 0;
}

async function dutyLogin(request, env, verifier) {
  if (request.headers.has("Authorization") || !request.body ||
      !/^application\/json(?:;\s*charset=utf-8)?$/i.test(request.headers.get("Content-Type") || "")) {
    return hoursResult({error:"请重新打开工时填报。"}, 400);
  }
  let input;
  try {
    const body = await readHoursBody(request, 256);
    if (!body) return hoursResult({error:"登录请求过大。"}, 413);
    const text = new TextDecoder("utf-8", { fatal:true }).decode(body);
    input = JSON.parse(text);
    // Two plain hex strings cannot contain colons. Reject duplicate keys too.
    if (!input || text.split(":").length !== 3 || Object.keys(input).length !== 2 ||
        !hex32(input.owner) || !hex32(input.proof)) throw new Error();
  } catch { return hoursResult({error:"登录请求格式无效。"}, 400); }

  // Use the existing shared D1 limiter table. Never store the proof, owner,
  // raw client address or session. Client-chosen owner IDs cannot reset limits.
  const ip = request.headers.get("CF-Connecting-IP") || "unknown";
  const bucketKey = "hours-login:" + await sha256Hex(utf8.encode(ip));
  const limit = await peekRateLimit(env, {bucketKey, limit:5, windowSeconds:300});
  if (!limit.allowed) return hoursResult({error:"验证次数过多，请稍后重试。",retryAfterSeconds:limit.retryAfterSeconds},429);
  if (!await checkDutyProof(input.proof, verifier)) {
    await env.DB.prepare(`INSERT INTO gateway_rate_limits (bucket_key,count,window_start_epoch)
      VALUES (?,1,?) ON CONFLICT(bucket_key) DO UPDATE SET
      count = CASE WHEN excluded.window_start_epoch - window_start_epoch >= 300 THEN 1 ELSE count+1 END,
      window_start_epoch = CASE WHEN excluded.window_start_epoch - window_start_epoch >= 300
        THEN excluded.window_start_epoch ELSE window_start_epoch END, updated_at = datetime('now')`)
      .bind(bucketKey, Math.floor(Date.now()/1000)).run();
    return hoursResult({error:"管理员身份核验失败，请重新登录。"},401);
  }
  const iat = Math.floor(Date.now()/1000);
  const expiresAt = iat + dutyLifetime;
  const segment = base64url(utf8.encode(JSON.stringify({
    v:1, aud:dutyAudience, owner:input.owner, iat, exp:expiresAt,
  })));
  const signature = await crypto.subtle.sign(dutySignature, await wxSigningKey(env,false),
    dutySignedBytes(segment,verifier));
  return hoursResult({token:"ha1." + segment + "." + base64url(signature), expiresAt});
}

function decodeSegment(segment) {
  const bytes = Uint8Array.from(atob(segment.replace(/-/g,"+").replace(/_/g,"/")), c => c.charCodeAt(0));
  if (base64url(bytes) !== segment) throw new Error();
  return bytes;
}

async function dutyOwner(auth, env, verifier) {
  const match = /^Hours ha1\.([a-zA-Z0-9_-]{1,512})\.([a-zA-Z0-9_-]{86})$/.exec(auth);
  if (!match) return null;
  const key = await wxPublicKey(env);
  try {
    if (!await crypto.subtle.verify(dutySignature, key, decodeSegment(match[2]), dutySignedBytes(match[1],verifier))) return null;
    const data = JSON.parse(new TextDecoder("utf-8",{fatal:true}).decode(decodeSegment(match[1])));
    const now = Math.floor(Date.now()/1000);
    if (data.v !== 1 || data.aud !== dutyAudience || !hex32(data.owner) || !Number.isSafeInteger(data.iat) ||
        data.exp !== data.iat + dutyLifetime || now < data.iat || now >= data.exp) return null;
    return "duty-admin:" + data.owner;
  } catch { return null; }
}

async function dutyRequest(request, url, env, verifier) {
  if (request.headers.has("Origin") || url.href !== origin + url.pathname)
    return hoursResult({error:"请从值班 App 打开。"},403);
  try {
    if (!verifier || !env.DUTY_HOURS_SIGNING_KEY_V1) throw new Error();
    if (url.pathname === "/v1/hours/admin-session") return await dutyLogin(request, env, verifier);
    const owner = await dutyOwner(request.headers.get("Authorization"),env,verifier);
    if (!owner) return hoursResult({error:"请重新验证值班管理员身份。"},401);
    if (url.pathname === "/v1/hours/wx-grant") return await wxGrant(request, env, owner);
    if (url.pathname !== "/v1/hours/access") return hoursResult({error:"权限不足。"},403);
    if (!request.body || !/^application\/json(?:;|$)/i.test(request.headers.get("Content-Type") || "") ||
        !/^\s*\{\s*\}\s*$/.test(new TextDecoder().decode(await readHoursBody(request,64) || new Uint8Array())))
      return hoursResult({error:"请求格式无效。"},400);
    return hoursResult({organizer:true});
  } catch { return hoursResult({error:"收表授权暂不可用，请稍后重试。"},503); }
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

export default {
  async fetch(request, env, ctx) {
    const url = new URL(request.url);
    if (url.origin !== origin) {
      return Response.json({ error: "Testing origin required" }, { status: 421 });
    }
    const path = url.pathname;
    const dutyAuth = /^Hours(?:\s|$)/i.test(request.headers.get("Authorization") || "");
    if (dutyAuth && (request.method !== "POST" || !["/v1/hours/access","/v1/hours/wx-grant"].includes(path)))
      return hoursResult({error:"该会话仅用于工时收表。"},403);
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
    if (path.startsWith("/v1/hours/")) {
      if (path === "/v1/hours/form" || path === "/v1/hours/submit") {
        return handleDutyHours(request, env, null, transferNotice);
      }
      const admins = hoursOrganizers(env);
      const policy = hoursPolicy(env, admins);
      if (path === "/v1/hours/ready" && request.method === "GET") {
        if (dutyVerifier(env,policy)) {
          try {
            await wxPublicKey(env);
            return hoursResult({organizerPolicy:policy, dutyAdmin:true});
          } catch { /* Existing wallet access is independent of duty login. */ }
        }
        return hoursResult({ organizerPolicy: policy });
      }
      if (request.method !== "POST") return hoursResult({ error:"请使用 POST。" },405);
      if (path === "/v1/hours/admin-session" || dutyAuth)
        return dutyRequest(request,url,env,dutyVerifier(env,policy));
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
    return gateway.fetch(request, { ...env, testingDirectory: testingDirectory(env), requireExactVoiceModel:true, ALLOW_APPLE_PRODUCTION_IAP: "false" }, ctx);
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
