// Testing-only same-origin site. A signed grant binds one management operation
// to its owner, task and exact body. Browser requests cannot access this path.
import {createHash,createPublicKey,verify} from "node:crypto";
import {processHours,transferHours,deadlineLimit} from "./storage.mjs";
import {toolsRoute} from "./tools.mjs";
import {createServer} from "node:http";
import {dutyHoursPage,dutyHoursCoverPath} from "../src/duty-hours-web.js";
import {coverPNG} from "../src/duty-hours-cover.js";

const headers = {"Cache-Control":"private, no-store","Referrer-Policy":"no-referrer",
  "X-Content-Type-Options":"nosniff","Cross-Origin-Resource-Policy":"same-origin"};
const error = (status,message)=>Response.json({error:message},{status,headers});
const invalid = ()=>error(400,"请重新打开原填报链接。");
const id = /^[a-f0-9]{32}$/;
const proof = /^[a-f0-9]{64}$/;
const cover = "/collect/cover-v2.png";
const authFields = ["id","proof","device"];
const submitFields = [...authFields,"values","confirm","version","addedCount","extrasBox"];

// Runs only in the CloudBase employee page, after the platform's own warning.
// The confirmation page navigates to its exact path without the invitation
// fragment. Do not try other tasks, search history, or send the fragment to us.
function resumeAfterConsent(task, parse, accept) {
  const here = location.href.split("#")[0];
  const matches = url => typeof url === "string" && url.split("#")[0] === here;
  if (!task || (location.hash && location.hash !== "#wechat_redirect") ||
      window.top !== window || (document.referrer && !matches(document.referrer))) return;

  let waiting = false;
  const receive = () => {
    if (!matches(location.href)) return;
    const part = parse(location.hash);
    if (!part) return;
    window.removeEventListener("hashchange",receive);
    accept(part);
  };
  // Some embedded browsers restore the fragment just after the page loads.
  window.addEventListener("hashchange",receive);
  try {
    const nav = window.navigation;
    if (nav && typeof nav.entries === "function") {
      const current = nav.currentEntry;
      if (!current || current.index < 1 || !matches(current.url)) return;
      const previous = nav.entries()[current.index - 1];
      if (!previous || previous.index !== current.index - 1 || !matches(previous.url)) return;
      const part = parse(new URL(previous.url).hash);
      if (!part) return;
      // Keep reload working with the original client-only fragment. No new
      // history entry, credentials in history.state, query, cookie or storage.
      try { history.replaceState(history.state,"","#" + part); } catch {}
      window.removeEventListener("hashchange",receive);
      accept(part);
      return;
    }

    // Older mobile WebViews lack Navigation API. Only traverse the immediately
    // preceding entry for a fresh, same-URL, self-referred confirmation visit.
    // No traversal on a bare external link, a reload, a popup or a return visit.
    const timing = performance.getEntriesByType("navigation")[0];
    const fresh = timing ? timing.type === "navigate" : performance.navigation?.type === 0;
    if (!fresh || !matches(document.referrer) || window.opener ||
        !/MicroMessenger|iPhone|iPad|Android/i.test(navigator.userAgent) ||
        history.length < 2 || history.state !== null) return;
    const key = "yong.hours.confirm." + task;
    const now = Date.now();
    if (Number(sessionStorage.getItem(key)) > now) return;
    sessionStorage.setItem(key,String(now + 60000));
    history.back();
    waiting = true;
  } catch { /* Blocked APIs leave manual recovery available. */ }
  return waiting;
}

// Adapt the fixed routes and confirmation flow of the reviewed employee page. Preserve its CSP nonce,
// fragment handling, same-origin requests, validation, encrypted drafts and receipts.
export async function formPage(origin) {
  const template = dutyHoursPage(origin);
  let html = await template.text();
  for (const [old, replacement] of [
    [String.raw`/^\/hours\/`, String.raw`/^\/collect\/`],
    ['"/hours/" + id','"/collect/" + id'],
    ['fetch("/v1/hours/" + route','fetch("/collect/" + route'],
    ["仅供部门内部使用。","测试环境 · 请使用模拟信息。"],
    ["从群消息恢复邀请","恢复填报邀请"],
    ["请向发起人索要「分享群链接」的文字消息，复制整条消息或完整网址，粘贴到下方。",
     "当前浏览器没有保留完整邀请。请从群聊复制发起人的填报链接，粘贴到下方。"],
    ['    $("restore").hidden = false;\n    alertUser("填报链接不完整，请从群里复制完整链接。");',
     `    const showRecovery = () => {
      if (secret) return;
      $("opening").hidden = true;
      $("restore").hidden = false;
    };
    const waiting = (${resumeAfterConsent.toString()})(id, invitationPart, part => {
      if (secret || pending) return;
      secret = part;
      $("opening").hidden = true;
      $("inviteText").value = "";
      enableInvitation();
    });
    if (waiting && !secret) {
      $("opening").hidden = false;
      window.setTimeout(showRecovery, 2200);
    } else showRecovery();`]
  ]) {
    if (html.split(old).length!==2) throw new Error("Employee template changed");
    html=html.replace(old,()=>replacement);
  }
  html=html.replaceAll(origin+dutyHoursCoverPath,origin+cover);
  if (html.includes("workers.dev") || html.includes("/hours/")) throw new Error("Unexpected upstream path");
  return new Response(html,{headers:template.headers});
}

function valid(body,submit) {
  if (!body || typeof body!=="object" || typeof body.id!=="string" || !id.test(body.id) ||
      typeof body.device!=="string" || !id.test(body.device) ||
      typeof body.proof!=="string" || !proof.test(body.proof) ||
      !Object.keys(body).every(k=>(submit?submitFields:authFields).includes(k))) return false;
  if (!submit) return true;
  if (!Number.isSafeInteger(body.version) || body.version<0 || typeof body.confirm!=="boolean" ||
      !Array.isArray(body.values) || !body.values.length || body.values.length>220 ||
      body.values.some(row=>!Array.isArray(row) || !row.length || row.length>12 ||
        row.some(x=>!Number.isFinite(x) || x<0 || x>31))) return false;
  if (!("addedCount" in body) && !("extrasBox" in body)) return true;
  return Number.isInteger(body.addedCount) && body.addedCount>=0 && body.addedCount<=20 &&
    typeof body.extrasBox==="string" && body.extrasBox.length<=65536 &&
    /^[A-Za-z0-9+/]+={0,2}$/.test(body.extrasBox);
}

async function readBody(stream,max) {
  const chunks=[];
  let size=0;
  for await (const chunk of stream.iterator({destroyOnReturn:false})) {
    size+=chunk.length;
    if (size>max) throw new RangeError();
    chunks.push(chunk);
  }
  return Buffer.concat(chunks);
}

const grantPattern=/^([A-Za-z0-9_-]{1,920})\.([A-Za-z0-9_-]{86})$/;
function authorize(key,token,action,task,bytes) {
  const parts=typeof token==="string" && grantPattern.exec(token);
  if (!parts || !id.test(task)) return null;
  try {
    const sig=Buffer.from(parts[2],"base64url");
    if (sig.toString("base64url")!==parts[2] || !verify("sha256",Buffer.from(parts[1],"ascii"),
        {key,dsaEncoding:"ieee-p1363"},sig)) return null;
    const payload=JSON.parse(Buffer.from(parts[1],"base64url").toString("utf8"));
    const now=Math.floor(Date.now()/1000);
    if (payload.v!==1 || payload.aud!=="hours-wx-collect" || payload.action!==action ||
        payload.id!==task || typeof payload.owner!=="string" || !proof.test(payload.owner) ||
        !Number.isSafeInteger(payload.iat) || payload.iat>now+10 || payload.exp!==payload.iat+90 ||
        payload.exp<=now || createHash("sha256").update(bytes).digest("hex")!==payload.digest) return null;
    return {owner:payload.owner,digest:payload.digest};
  } catch { return null; }
}

async function handle(req,origin,store,key,tools) {
  if (req.url.startsWith("/collect/tools/"))
    return toolsRoute(req,origin,tools,authorize.bind(null,key),readBody);
  if (!/^\/collect\//.test(req.url)) return error(404,"未找到填报入口。");
  const path=req.url.split("?")[0];
  if (req.method==="GET" || req.method==="HEAD") {
    if (path===cover) return new Response(Buffer.from(coverPNG,"base64"),{
      headers:{"Content-Type":"image/png","Cache-Control":"public, max-age=3600","X-Content-Type-Options":"nosniff"}});
    if (/^\/collect\/[a-f0-9]{32}\/?$/.test(path)) return formPage(origin);
  }
  const admin=/^\/collect\/manage\/(create|enhance|status|return|close|extend|delete|transfer)$/.exec(req.url);
  const staff=/^\/collect\/(form|submit)$/.exec(req.url);
  if (!admin && !staff) return error(404,"未找到填报入口。");
  if (req.method!=="POST") return error(405,"请从填报页操作。");
  const grant=req.headers["x-hours-grant"];
  if (req.headers.authorization || (admin ?
      (req.headers.origin || !grant || !grantPattern.test(grant)) :
      (req.headers.origin!==origin || grant))) return error(403,"请从原始填报入口操作。");
  if (req.headers["content-type"]?.split(";")[0].trim().toLowerCase()!=="application/json")
    return error(415,"填报数据格式不正确。");
  const action=(admin||staff)[1];
  const max={form:2048,submit:98304,create:1572864,enhance:2097152,transfer:5*1024*1024}[action] || 65536;
  let body,bytes;
  try {
    bytes=await readBody(req,max);
    body=JSON.parse(new TextDecoder("utf8",{fatal:true}).decode(bytes));
  } catch(e){return e instanceof RangeError ? error(413,"填报内容过长。") : invalid();}
  if (!body || typeof body.id!=="string" || !id.test(body.id)) return invalid();
  if (!admin && !valid(body,action==="submit")) return invalid();
  let response;
  if (admin) {
    const ticket=authorize(key,grant,action,body.id,bytes);
    if (!ticket) return error(403,"收表授权已失效，请重新打开任务。");
    if (action==="transfer")
      response=await transferHours(store,body,ticket.owner,ticket.digest);
    else if (["create","extend"].includes(action) && body.deadline>=deadlineLimit)
      response=error(400,"超过微信体验环境可用时间。");
    else response=await processHours(store,action,body,ticket.owner);
    response.headers.set("X-Hours-Result","collection-v1");
  } else response=await processHours(store,action,body);
  return response;
}

export function server({origin,store,issuer,tools}) {
  const key=createPublicKey({key:Buffer.from(issuer,"base64"),type:"spki",format:"der"});
  if (key.asymmetricKeyType!=="ec" || key.asymmetricKeyDetails.namedCurve!=="prime256v1" || !store)
    throw Error("Expected a P-256 Testing issuer and test-only storage");
  return createServer(async (req,res)=>{
    try {
      const response=await handle(req,origin,store,key,tools);
      const content=req.method==="HEAD"?null:Buffer.from(await response.arrayBuffer());
      res.writeHead(response.status,Object.fromEntries(response.headers));
      res.end(content);
    } catch {
      if (!res.headersSent) res.writeHead(503, {...headers,"Content-Type":"application/json"});
      res.end(JSON.stringify({error:"测试服务连接中断，请稍后核对状态。"}));
    }
  });
}
