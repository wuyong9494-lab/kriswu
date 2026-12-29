// Employee view served by the test Worker. The invite fragment never belongs
// in requests, analytics, log messages or persistent browser storage.
export const dutyHoursCoverPath = "/hours/cover-v1.png";

export function dutyHoursPage(origin, head = false) {
  const nonce = crypto.randomUUID().replaceAll("-", "");
  // Only the Worker's fixed origin is used. The page URL would contain a task ID.
  const cover = new URL(dutyHoursCoverPath, origin).href;
  return new Response(head ? null : `<!doctype html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<meta name="color-scheme" content="light dark">
<title>部门工时填报</title>
<meta name="description" content="核对姓名和工号，按项目填写出勤天数。">
<meta property="og:type" content="website">
<meta property="og:site_name" content="部门工作台">
<meta property="og:title" content="部门工时填报">
<meta property="og:description" content="核对姓名和工号，按项目填写出勤天数。">
<meta property="og:image" content="${cover}">
<meta property="og:image:type" content="image/png">
<meta property="og:image:width" content="320">
<meta property="og:image:height" content="320">
<link rel="icon" type="image/png" sizes="320x320" href="${cover}">
<style nonce="${nonce}">
:root {
  --bg:#f4f7f5; --surface:#fff; --ink:#123537; --muted:#516869; --line:#d5e1dc;
  --accent:#006859; --soft:#ddf3ec; --positive:#006859; --action:#006859;
  --warn:#943e13; --notice:#fff1df; --focus:#1b69cf;
  font:100%/1.5 -apple-system,BlinkMacSystemFont,"PingFang SC","Microsoft YaHei",sans-serif;
  background:var(--bg); color:var(--ink); font-variant-numeric:tabular-nums;
}
@media(prefers-color-scheme:dark){
  :root { --bg:#101919; --surface:#192727; --ink:#f1fcfa; --muted:#b2c8c6; --line:#3a5250;
    --accent:#73e4cd; --soft:#1a3939; --positive:#88e6c7; --action:#067664;
    --warn:#ffd2ac; --notice:#462a22; --focus:#99cdff; }
}
* {box-sizing:border-box; min-width:0;}
[hidden] {display:none!important;}
body, h1,h2,p {margin:0;}
body {overflow-wrap:anywhere;}
main {margin:auto; max-width:40rem; padding:max(18px,env(safe-area-inset-top)) 16px max(24px,env(safe-area-inset-bottom));}
p,.sub {color:var(--muted); font-size:.9rem;}
button,input {font:inherit; color:inherit; border-radius:.8rem;}
button {min-height:44px; cursor:pointer; background:none; border:0; color:var(--accent); font-weight:600; padding:.55rem .7rem; touch-action:manipulation;}
button:active {opacity:.72;}
button:disabled {opacity:.62; cursor:default;}
button.primary {color:white; background:var(--action); width:100%; min-height:50px;}
button.secondary {background:var(--soft); width:100%; margin-top:.75rem;}
input:not([type=checkbox]) {width:100%; min-height:48px; display:block; background:var(--surface); padding:.65rem .8rem; border:1px solid var(--line); font-size:max(16px,1rem);}
input::placeholder {color:var(--muted); opacity:.9;}
input[aria-invalid=true] {border-color:var(--warn);}
input[type=checkbox] {accent-color:var(--action); width:1.4rem; height:1.4rem; flex-shrink:0;}
:focus-visible {outline:3px solid var(--focus); outline-offset:2px;}
h1 {font-size:1.8rem; line-height:1.25; margin:.6rem 0 .4rem; letter-spacing:-.03em;}
h2 {font-size:1.2rem; line-height:1.4;}
h2:focus {outline:none;}
.row {display:flex; flex-wrap:wrap; gap:.5rem; justify-content:space-between; align-items:center;}
.brand {display:flex; align-items:center; gap:.6rem; color:var(--accent); font-weight:700; font-size:1rem;}
.brand img {border-radius:8px;}
.card {background:var(--surface); border:1px solid var(--line); border-radius:1.1rem; padding:1rem; margin-top:.9rem;}
#login {max-width:29rem; margin:clamp(1.25rem,7vh,4rem) auto 0;}
#login .card {margin:1.5rem 0 1rem; padding:clamp(1rem,5vw,1.6rem);}
#login label {display:block; margin-bottom:1.2rem; font-weight:600;}
#login input {margin-top:.45rem; font-weight:400;}
#privacy {max-width:29rem; margin:.8rem auto; font-size:.83rem; color:var(--muted);}
#privacy strong {color:var(--ink);}
.alert {margin:.8rem 0; padding:.85rem; color:var(--warn); background:var(--notice); border-radius:.8rem;}
#who {font-size:1.4rem;}
#meta {font-size:.83rem; margin:.2rem 0 .85rem;}
#editorTitle {font-size:1rem;}
#months {display:flex; gap:.55rem; overflow:auto; padding:.35rem 4px; margin:0 -4px; scroll-padding-inline:4px;}
#months button {display:flex; flex-direction:column; align-items:stretch; background:var(--surface);
  text-align:left; border:1px solid var(--line); padding:.75rem; border-radius:1rem; flex:1 0 8.4rem;}
#months button:only-child {max-width:none;}
#months button[aria-pressed=true] {background:#075d54; border-color:#075d54; color:#fff;}
#months span {font-size:.92rem; margin-top:.35rem; font-weight:500;}
#months small {font-size:.82rem; color:var(--accent); font-weight:600;}
#months i {display:block; height:5px; margin:.55rem 0 .45rem; border-radius:4px; background:var(--line); overflow:hidden;}
#months i::after {content:""; display:block; height:100%; width:var(--ratio); background:var(--accent);}
#months [aria-pressed=true] small {color:#bafce3;}
#months [aria-pressed=true] i {background:#ffffff3d;}
#months [aria-pressed=true] i::after {background:#a1f1d3;}
#months [aria-pressed=true] .problem {color:#ffe5b0;}
#employment {margin:.35rem 0; padding:.4rem .75rem;}
#employment button {padding:.4rem 0;}
#employment label {font-size:.86rem; color:var(--muted);}
#employmentState {color:var(--ink);}
#employment>div {flex:1 1 9rem;}
#departure {margin-top:.55rem;}
#periodHint {margin-top:.55rem;}
#returned {margin-bottom:.8rem;}
#draftBox {display:flex; flex-wrap:wrap; align-items:center; justify-content:space-between; gap:.3rem; color:var(--accent);}
#draftBox button {font-size:.85rem; padding:.25rem 0;}
#draftBox.failed {color:var(--warn);}
#filters {display:flex; flex-wrap:wrap; gap:.5rem; margin-top:.6rem;}
#filters button {flex:1 0 auto; max-width:100%; padding:.45rem .7rem; font-size:.9rem; border:1px solid var(--line); background:var(--surface);}
#filters [aria-pressed=true] {border-color:var(--accent); background:var(--soft);}
#suggestions button {display:flex; gap:.8rem; align-items:center; justify-content:space-between;
  width:100%; margin-top:.5rem; border:1px dashed var(--accent); background:var(--soft); text-align:left;}
#suggestions span:first-child {flex:1; font-size:.9rem; color:var(--ink);}
#projectActions {display:flex; flex-wrap:wrap; align-items:center; gap:.5rem; margin-top:.75rem;}
#projectActions input {flex:1 1 9rem;}
#addProject {background:var(--soft); flex:1 1 auto; min-height:48px;}
#picker {margin-top:.8rem;}
#picker h2 {margin-bottom:.2rem;}
#picker .row button {padding-inline:0;}
#catalogSearch {margin-top:.8rem;}
#resultsCount {margin-top:.9rem;}
#results button {width:100%; display:flex; gap:.65rem; align-items:center; text-align:left;
  border:1px solid var(--line); padding:.9rem; margin-top:.55rem; background:var(--surface);}
#results button>span:first-child {flex:1 1 auto; color:var(--ink);}
#results .sub, #results b {display:block;}
#results .sub {font-weight:400;}
#results button:disabled {opacity:1;}
#results button:disabled span {color:var(--muted);}
#custom label {font-weight:600; display:block; margin:.9rem 0;}
#custom input {font-weight:400; margin-top:.3rem;}
input[type=date] {text-align:left; appearance:none;}
input[type=date]::-webkit-date-and-time-value {text-align:left;}
#entries .dates {margin:-.35rem 0 .6rem;}
#entries .added {color:var(--accent); font-weight:600;}
#entries .remove {padding:.4rem; font-size:.9rem;}
#entries .warn,#details .warn {color:var(--warn);}
#entries input[aria-invalid=true] {border-color:var(--warn);}
#periodHint {color:var(--warn);}
#employmentReview {margin:.7rem 0;}
#picker input {scroll-margin-block:6rem;}

#hint,#nothing {margin-top:.6rem; font-size:.85rem;}
#entries .card {margin-top:.65rem;}
#entries .title {font-weight:600; margin:.25rem 0 .7rem;}
#entries .line {display:flex; flex-wrap:wrap; gap:.55rem; align-items:center;}
#entries .line input {flex:1 1 4rem; font-weight:600;}
#entries .line button {font-size:.9rem; background:var(--soft); flex:0 1 auto;}
#entries input {scroll-margin-block:6rem 12rem;}
#totals {font-size:.91rem; font-weight:600; color:var(--accent); flex:1 1 11rem;}
.dock .row {min-height:44px; padding-bottom:.2rem;}
#next {padding-inline:0; font-size:.9rem;}
#totals.problem,#months .problem {color:var(--warn);}
.dock {position:sticky; bottom:0; background:var(--bg); border-top:1px solid var(--line); margin-top:.85rem; padding:.35rem 0 max(.6rem,env(safe-area-inset-bottom));}
#details p {margin-top:.5rem;}
#details .row {align-items:baseline; margin-top:.75rem; padding-top:.65rem; border-top:1px solid var(--line); font-size:.93rem;}
#details .row span {flex:1 1 10rem;}
#details .row b {color:var(--positive);}
#agreement {display:flex; gap:.55rem; align-items:center;}
#reviewPane .actions {display:grid; grid-template-columns:1fr 2fr; gap:.6rem; margin-top:.8rem;}
#done {text-align:center; padding:1.35rem .75rem;}
#done h2 {color:var(--positive); font-size:1.55rem;}
#done h2::before {display:block; content:"✓"; line-height:2.5rem; width:2.5rem; border-radius:50%;
  margin:0 auto .5rem; color:var(--accent); background:var(--soft);}
#details .summary {border:0; margin:0; padding:0; align-items:center;}
#details .summary h2 {flex:1 1 10rem; font-size:1.05rem;}
#details .summary button {padding-inline:0; font-size:.9rem;}
#done p {margin:.5rem 0;}
@media(max-height:540px),(max-width:20rem) { .dock {position:static;} }
body.typing .dock {position:static;}
html {scroll-padding-bottom:9rem;}
@media(min-width:500px){ main {padding-inline:24px;} }
</style>
</head>
<body>
<main>
<header class="row">
 <div class="brand"><img src="${cover}" width="31" height="31" alt="">部门工作台</div>
 <button id="exit" hidden>切换人员</button>
</header>
<noscript>请启用 JavaScript 后重新打开填报链接。</noscript>
<section id="login">
 <h1>工时填报</h1>
 <p>用本人姓名和工号查看项目，按月填写实际出勤天数。</p>
 <form id="identity" class="card" method="post" autocomplete="off">
  <label>姓名<input id="name" required maxlength="80" placeholder="请输入姓名" enterkeyhint="next"></label>
  <label>员工编号<input id="employee" required maxlength="80" autocapitalize="off" spellcheck="false" placeholder="请输入完整工号，保留开头的 0" enterkeyhint="go"></label>
  <button class="primary" id="open" disabled>查看我的项目</button>
 </form>
</section>
<div id="status" class="alert" role="alert" tabindex="-1" hidden></div>
<button id="reload" class="secondary" hidden>重新核对提交状态</button>
<p id="privacy"><strong>仅供部门内部使用。</strong>请用个人设备，勿转发链接。本机草稿加密保存，7 天内且截止前可恢复。提交后用原浏览器修改，换机请联系负责人退回。</p>
<section id="task" hidden>
 <h1 id="who"></h1>
 <p id="meta"></p>
 <p class="alert" id="returned" hidden>原记录已退回，暂不计入汇总。请核对全部月份后重新提交。</p>
 <section id="edit" hidden>
  <h2 id="editorTitle" tabindex="-1">分配出勤天数</h2>
  <div id="months" role="group" aria-label="选择填报月份"></div>
  <div class="card row" id="employment" hidden>
   <div>
    <span class="sub">入职时间　<span id="joined"></span></span><br>
    <label for="departure">离职时间　</label><span class="sub" id="employmentState"></span>
   </div>
   <button id="changeDeparture" aria-controls="departure">填写</button>
   <input type="date" id="departure" hidden autocomplete="off" max="2099-12-31">
  </div>
  <p id="periodHint" role="status" hidden></p>
  <div id="draftBox" class="sub" hidden><span id="draftStatus" role="status"></span><button id="discardDraft">放弃草稿</button></div>
  <div id="projectActions">
   <input type="search" id="filter" hidden aria-label="筛选我的项目" placeholder="搜索我的项目" autocomplete="off">
   <button id="addProject" hidden>＋ 添加项目</button>
  </div>
  <div id="filters" hidden>
   <button id="recentOnly" aria-pressed="false">常用项目</button>
   <button id="enteredOnly" aria-pressed="false">只看已填</button>
  </div>
  <div id="suggestions" hidden></div>
  <p id="legacy" hidden>如需新增项目或填写离职时间，请发起人在原任务点「启用新项目与离职填报」，然后重新打开原链接。</p>
  <p id="hint">空白按 0 天计算，点「填余」分配当月剩余天数。</p>
  <div id="entries"></div>
  <p id="nothing" hidden>没有匹配的项目，试试其他关键词。</p>
  <div class="dock">
   <div class="row"><div id="totals" aria-live="polite"></div><button id="next" hidden>下一月 ›</button></div>
   <button id="locate" hidden>定位有误的项目</button>
   <button id="review" class="primary">核对全部月份</button>
  </div>
 </section>
 <section id="picker" hidden>
  <div class="row"><h2 id="pickerTitle" tabindex="-1">添加项目</h2><button id="cancelPicker">返回填报</button></div>
  <section id="listPane">
   <input id="catalogSearch" type="search" autocomplete="off" autocapitalize="off" spellcheck="false" aria-label="搜索项目清单" placeholder="输入项目编号或名称">
   <div class="row"><p id="resultsCount" role="status"></p><button id="showCustom">找不到？手动填写</button></div>
   <div id="results"></div>
   <button class="secondary" id="moreResults">查看更多</button>
  </section>
  <section id="customPane" hidden>
   <p>清单外的项目由负责人核对，请按正式立项资料填写。</p>
   <form id="custom" class="card" method="post" autocomplete="off">
    <label>项目编号<input required id="customCode" maxlength="64" autocapitalize="off" spellcheck="false" placeholder="保留完整编号和开头的 0"></label>
    <label>项目名称<input required id="customTitle" maxlength="120" placeholder="填写正式名称"></label>
    <label>开始时间（选填）<input id="customStart" type="date" min="1900-01-01" max="2099-12-31"></label>
    <label>结束时间（选填）<input id="customEnd" type="date" min="1900-01-01" max="2099-12-31"></label>
    <p id="customWarning" class="alert" role="alert" hidden></p>
    <button class="primary" id="addCustom">添加并填写天数</button>
    <button type="button" class="secondary" id="backToList">返回项目清单</button>
   </form>
  </section>
 </section>
 <section id="reviewPane" hidden>
  <div id="done" class="card" hidden role="status">
   <h2 tabindex="-1">已提交</h2>
   <p id="receipt"></p>
   <button id="modify" class="secondary">修改填报</button>
  </div>
  <h2 id="reviewTitle" tabindex="-1">核对出勤天数</h2>
  <p id="employmentReview" hidden></p>
  <div id="details"></div>
  <div id="check">
   <label id="agreement" class="alert" hidden><input type="checkbox" id="confirm"><span id="reason"></span></label>
   <p id="lock">提交后计入部门汇总。截止前可用此浏览器修改。</p>
   <div class="actions"><button id="back">返回修改</button><button id="send" class="primary">确认提交</button></div>
  </div>
 </section>
</section>
</main>
<script nonce="${nonce}">${employeeClient}</script>
</body>
</html>`, { headers: {
    "Content-Type": "text/html; charset=utf-8",
    "Cache-Control": "private, no-store",
    "Referrer-Policy": "no-referrer",
    "X-Frame-Options": "DENY",
    "X-Content-Type-Options": "nosniff",
    "Permissions-Policy": "camera=(), microphone=(), geolocation=()",
    "Content-Security-Policy": "default-src 'none'; connect-src 'self'; img-src 'self'; frame-ancestors 'none'; form-action 'none'; base-uri 'none'; script-src 'nonce-" + nonce + "'; style-src 'nonce-" + nonce + "'",
  } });
}

const employeeClient = String.raw`
"use strict";
(function () {
  const $ = id => document.getElementById(id);
  const id = (location.pathname.match(/^\/hours\/([0-9a-f]{32})\/?$/) || [])[1];
  const secret = location.hash.slice(1);
  const digest = text => crypto.subtle.digest("SHA-256", new TextEncoder().encode(text));
  const hex = data => Array.from(new Uint8Array(data), v => v.toString(16).padStart(2, "0")).join("");
  const days = hundredths => String(hundredths / 100);
  const label = m => m.key.replace("-", "年") + "月";
  const stamp = seconds => new Date((seconds + 28800) * 1000).toISOString().slice(0,16).replace("T", " ");
  let auth, record, projects, inputs, month, pending = false, dirty = false;
  let submissionState = "ready";
  let personKey, info, catalog, catalogCodes, originalCount, shown;
  let cache, recentCodes = new Set(), suggested = [], previousLabel = "";
  let recentOnly = false, enteredOnly = false;
  const canonical = code => code.trim().normalize("NFKC").toUpperCase();
  const period = p => p.start && p.end ? p.start + " 至 " + p.end :
    p.start ? p.start + " 起 · 进行中" : p.end ? "截至 " + p.end : "";
  const outside = (key, start, end) => (start && key < start.slice(0,7)) || (end && key > end.slice(0,7));
  const originalDeparture = () => info && info.departure || "";
  const departure = () => originalDeparture() || $("departure").value;
  const absent = key => info && outside(key, info.joined, departure());
  const manual = p => !catalogCodes.has(canonical(p.code));
  const validDate = date => {
    if (date === "") return true;
    if (typeof date !== "string" || !/^\d{4}-\d{2}-\d{2}$/.test(date)) return false;
    const d = new Date(date + "T00:00:00Z");
    return Number.isFinite(d.getTime()) && d.toISOString().slice(0,10) === date;
  };
  const projectValid = p => p && typeof p.code === "string" && p.code.trim() &&
    typeof p.title === "string" && p.title.trim() && validDate(p.start) && validDate(p.end);
  const node = (tag, text, className) => {
    const n = document.createElement(tag);
    if (text != null) n.textContent = text;
    if (className) n.className = className;
    return n;
  };

  // Integer hundredths are used up to the API boundary, including autofill.
  function units(raw) {
    const text = String(raw).trim().replace(/[。．,，]/g, ".");
    if (!text) return 0;
    if (!/^(?:[0-9]+(?:\.[0-9]{0,2})?|\.[0-9]{1,2})$/.test(text)) return NaN;
    const value = Math.round(Number(text) * 100);
    return value <= 3100 ? value : NaN;
  }

  function deviceID() {
    const k = "yong.hours.device." + id;
    try {
      let value = localStorage.getItem(k);
      if (!value || !/^[a-f0-9]{32}$/.test(value)) {
        value = hex(crypto.getRandomValues(new Uint8Array(16)));
        localStorage.setItem(k, value);
        if (localStorage.getItem(k) !== value) throw new Error();
      }
      return value;
    } catch {
      throw new Error("此浏览器无法保留设备信息，请退出无痕模式或允许网站存储后再试。");
    }
  }

  const importKey = async name => crypto.subtle.importKey("raw", await digest(name),
    "AES-GCM", false, ["decrypt","encrypt"]);

  async function unlock(box, key) {
    try {
      const data = Uint8Array.from(atob(box), c => c.charCodeAt(0));
      const bytes = await crypto.subtle.decrypt({name:"AES-GCM", iv:data.slice(0,12)}, key, data.slice(12));
      return JSON.parse(new TextDecoder().decode(bytes));
    } catch {
      throw new Error("未能打开项目清单，请核对姓名、工号和原始链接。");
    }
  }

  async function seal(value, key) {
    const iv = crypto.getRandomValues(new Uint8Array(12));
    const bytes = await crypto.subtle.encrypt({name:"AES-GCM",iv}, key, new TextEncoder().encode(JSON.stringify(value)));
    const packed = new Uint8Array(12 + bytes.byteLength);
    packed.set(iv);
    packed.set(new Uint8Array(bytes),12);
    let binary = "";
    for (let i = 0; i < packed.length; i += 8192) binary += String.fromCharCode(...packed.subarray(i,i+8192));
    return btoa(binary);
  }

  async function sealExtras() {
    const additions = projects.slice(originalCount);
    return {addedCount:additions.length, extrasBox:await seal({departure:departure(),additions}, personKey)};
  }

  // Encrypt only edited fields. Never persist the roster, invite, verifier, or catalogue.
  // Both keys are derived after /form authorizes this person on this device.
  const draftPrefix = "yong.hours.edit.";
  async function localDraft(suffix, device) {
    const scope = id + ":" + device + ":" + suffix;
    return {
      slot: draftPrefix + hex(await digest("slot:" + scope)),
      key: await importKey("draft:" + scope), revision:0, saved:false, seen:null
    };
  }

  function pruneDrafts() {
    try {
      for (let i=localStorage.length-1; i>=0; i--) {
        const slot = localStorage.key(i);
        if (!slot || !slot.startsWith(draftPrefix)) continue;
        const until = Number((localStorage.getItem(slot) || "").split(".",1)[0]);
        if (!Number.isSafeInteger(until) || until <= Date.now()) localStorage.removeItem(slot);
      }
    } catch { /* The identity step gives a clear message when storage is disabled. */ }
  }

  function draftNotice(message, failed = false) {
    $("draftBox").hidden = !message;
    $("draftBox").setAttribute("aria-busy","false");
    $("draftBox").classList.toggle("failed", failed);
    $("draftStatus").textContent = message || "";
  }

  function clearDraft() {
    if (!cache) return;
    cache.revision++;
    cache.saved = false;
    try {
      if (cache.seen && localStorage.getItem(cache.slot) === cache.seen) {
        localStorage.removeItem(cache.slot);
        cache.seen = null;
      }
    } catch { /* A different server version also invalidates any remaining draft. */ }
    draftNotice();
  }

  async function changed() {
    dirty = true;
    const local = cache;
    if (!local) return;
    const revision = ++local.revision;
    local.saved = false;
    $("draftBox").setAttribute("aria-busy","true");
    const until = Math.min(record.deadline * 1000, Date.now() + 7*86400000);
    try {
      const box = await seal({until, version:record.version, returned:record.returned,
        months:record.months.map(m => m.key), month, inputs,
        additions:projects.slice(originalCount), date:$("departure").value,
        dateOpen:!$("departure").hidden}, local.key);
      if (local !== cache || revision !== local.revision) return;
      if (until <= Date.now()) return draftNotice("已到截止时间，请联系负责人。", true);
      // Never overwrite edits made in another tab.
      if (localStorage.getItem(local.slot) !== local.seen) {
        return draftNotice("另一页面的草稿已变化，本页未保存。请核对后再提交。", true);
      }
      const value = until + "." + box;
      localStorage.setItem(local.slot,value);
      local.seen = value;
      local.saved = true;
      draftNotice("草稿已加密保存在本机 · 未提交");
    } catch {
      if (local === cache && revision === local.revision) draftNotice("本机保存失败，请勿关闭页面。", true);
    }
  }

  // Called only after fresh authenticated server data. A newer submission or
  // return always wins. Never replay an abandoned POST on restore.
  async function readDraft(data, decoded) {
    try {
      cache.seen = localStorage.getItem(cache.slot);
      if (!cache.seen) return;
      const [expiry, box] = cache.seen.split(".");
      const value = await unlock(box, cache.key);
      if (value.until === Number(expiry) && value.until > Date.now() &&
          value.version === data.version && data.returned === value.returned &&
          Array.isArray(value.months) && value.months.length === data.months.length &&
          value.months.every((m,j) => m === data.months[j].key) &&
          Number.isInteger(value.month) && value.month >= 0 && value.month < data.months.length &&
          Array.isArray(value.additions) && value.additions.length <= 20 &&
          value.additions.every(projectValid) && validDate(value.date) &&
          (decoded.employment || (!value.date && !value.additions.length)) &&
          Array.isArray(value.inputs) && value.inputs.length === decoded.original + value.additions.length &&
          value.inputs.every(row => Array.isArray(row) && row.length === data.months.length &&
            row.every(s => typeof s === "string" && s.length <= 16))) return value;
    } catch { /* Discard an expired, corrupt, or unrelated local draft. */ }
    clearDraft();
  }

  function discardDraft() {
    if (pending || !dirty || !window.confirm("放弃本机草稿？已提交的记录不受影响。")) return;
    clearDraft();
    populate(record,cache.baseline);
  }

  async function decode(data, key) {
    const mismatch = new Error("本次项目、日期或月份与原表不匹配，请联系负责人核对。");
    const rows = await unlock(data.box,key);
    if (!Array.isArray(rows) || !rows.length ||
        !rows.every(p => typeof p.code === "string" && typeof p.title === "string")) throw mismatch;
    let employment = null, list = [], extra = {departure:"",additions:[]};
    if (data.infoBox) {
      employment = await unlock(data.infoBox,key);
      list = await unlock(data.catalogBox,await importKey("catalog:" + secret));
      if (!employment || !validDate(employment.joined) || !validDate(employment.departure) ||
          !Array.isArray(employment.projects) || employment.projects.length !== rows.length ||
          !employment.projects.every((p,i) => projectValid(p) && p.code === rows[i].code && p.title === rows[i].title) ||
          !Array.isArray(list) || !list.every(projectValid)) throw mismatch;
      if (data.extrasBox) {
        extra = await unlock(data.extrasBox,key);
        if (!extra || !validDate(extra.departure) || !Array.isArray(extra.additions) ||
            !extra.additions.every(projectValid) || !data.values) throw mismatch;
      }
    } else if (data.extrasBox || data.catalogBox) throw mismatch;
    const all = (employment ? employment.projects : rows).concat(extra.additions);
    if ((data.addedCount || 0) !== extra.additions.length || extra.additions.length > 20 ||
        !validForm(data,all.length)) throw mismatch;
    return {employment,list,all,original:rows.length,date:extra.departure};
  }

  function validForm(data, count) {
    return data && Array.isArray(data.months) && data.months.length &&
      data.months.every(m => /^\d{4}-(0[1-9]|1[0-2])$/.test(m.key) && Number.isInteger(m.days) && m.days >= 0 && m.days <= 31) &&
      Number.isSafeInteger(data.version) && Number.isSafeInteger(data.deadline) &&
      Number.isSafeInteger(data.submittedAt) && typeof data.returned === "boolean" &&
      (data.values === null ? !data.submittedAt : Array.isArray(data.values) && data.values.length === count &&
        data.values.every(row => Array.isArray(row) && row.length === data.months.length &&
          row.every(v => typeof v === "number" && Number.isFinite(units(v)))));
  }

  async function request(route, payload) {
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), 18000);
    let response, data;
    try {
      response = await fetch("/v1/hours/" + route, {
        method:"POST", headers:{"Content-Type":"application/json"}, body:JSON.stringify(payload),
        signal:controller.signal, redirect:"error", credentials:"omit", cache:"no-store", referrerPolicy:"origin"
      });
      data = await response.json();
    } catch {
      throw new Error("网络中断或服务暂不可用，请检查网络后重试。");
    } finally { clearTimeout(timer); }
    if (!response.ok) {
      const msg = data && typeof data.error === "string" ? data.error : "填报请求未成功，请稍后再试。";
      const error = new Error(msg);
      error.status = response.status;
      throw error;
    }
    return data;
  }

  function alertUser(message, canReload) {
    $("status").textContent = message || "";
    $("status").hidden = !message;
    $("reload").hidden = !canReload;
    if (message) {
      $("status").focus();
      $("status").scrollIntoView({block:"center"});
    }
  }

  // An HTTP request can finish before we know whether the write succeeded.
  function reviewControls() {
    const locked = pending || submissionState !== "ready";
    $("back").disabled = $("confirm").disabled = locked;
    for (const edit of $("details").querySelectorAll?.("button") || []) edit.disabled = locked;
    $("send").disabled = locked || (!$("agreement").hidden && !$("confirm").checked);
    $("send").textContent = pending ? "正在核对…" : submissionState === "closed" ? "已结束" :
      submissionState === "verify" ? "请先核对状态" : "确认提交";
  }

  function busy(value) {
    pending = value;
    for (const item of ["open","exit","reload","name","employee"]) $(item).disabled = value;
    $("open").textContent = value ? "正在核对…" : "查看我的项目";
    reviewControls();
  }

  function sessionReset() {
    if (pending || (dirty && !window.confirm(cache && cache.saved ?
        "本机草稿已加密保存。再次核对本人身份后可恢复。确认切换？" :
        "草稿未保存，切换后可能丢失本次修改。确认切换？"))) return;
    auth = record = projects = inputs = personKey = info = catalog = catalogCodes = null;
    cache = null;
    recentCodes.clear();
    suggested = [];
    previousLabel = "";
    draftNotice();
    submissionState = "ready";
    $("departure").value = "";
    $("catalogSearch").value = "";
    $("custom").reset();
    $("picker").hidden = true;
    for (const id of ["joined","employmentState","employmentReview","periodHint","results","resultsCount","customWarning"]) $(id).replaceChildren();
    dirty = false;
    $("identity").reset();
    $("filter").value = "";
    $("who").textContent = $("meta").textContent = $("receipt").textContent = $("reason").textContent = $("totals").textContent = "";
    for (const id of ["months","entries","details","suggestions","recentOnly","enteredOnly"]) $(id).replaceChildren();
    $("exit").hidden = $("task").hidden = true;
    $("login").hidden = $("privacy").hidden = false;
    alertUser();
    window.scrollTo(0,0);
  }

  function populate(data, decoded, draft) {
    submissionState = "ready";
    if (!draft) clearDraft();
    cache.baseline = decoded;
    record = data;
    info = decoded.employment;
    catalog = decoded.list;
    catalogCodes = new Set(catalog.map(p => canonical(p.code)));
    // Ignore ambiguous catalogue identifiers. History supplies codes, never
    // names, dates or amounts. All suggestions come from this task's list.
    cache.catalogue = new Map();
    for (const p of catalog) {
      const code = canonical(p.code);
      cache.catalogue.set(code, cache.catalogue.has(code) ? null : p);
    }
    originalCount = decoded.original;
    projects = draft ? decoded.all.slice(0,originalCount).concat(draft.additions) : decoded.all.slice();
    $("departure").value = draft ? draft.date : decoded.date;
    $("departure").removeAttribute("aria-invalid");
    if (info) {
      $("departure").min = info.joined || "1900-01-01";
      $("joined").textContent = info.joined || "原表未录入";
      displayDeparture((draft ? draft.dateOpen : !!decoded.date) && !info.departure);
    }
    $("employment").hidden = $("addProject").hidden = !info;
    $("legacy").hidden = !!info;
    $("picker").hidden = true;
    inputs = draft ? draft.inputs : projects.map((_,i) => data.months.map((_,j) =>
      data.values && data.values[i][j] !== 0 ? String(data.values[i][j]) : ""));
    month = draft ? draft.month : 0;
    dirty = cache.saved = !!draft;
    if (draft) draftNotice(data.submittedAt ? "已恢复修改草稿 · 尚未更新原提交" : "已恢复本机草稿 · 未提交");
    $("returned").hidden = !data.returned;
    updateMeta();
    $("login").hidden = $("privacy").hidden = true;
    $("task").hidden = $("exit").hidden = false;
    $("filter").value = "";
    if (!draft && record.submittedAt && !record.returned) showReview(true);
    else showEditor();
  }

  async function openForm(event) {
    event.preventDefault();
    if (pending || $("open").disabled || auth) return;
    const name = $("name").value.trim(), number = $("employee").value.trim();
    if (!name || !number) return alertUser("请填写本人姓名和完整员工编号。");
    alertUser();
    busy(true);
    try {
      const suffix = secret + ":" + name + ":" + number;
      const identity = {id, device:deviceID(), proof:hex(await digest("proof:" + suffix))};
      const data = await request("form", identity);
      const key = await importKey("key:" + suffix);
      const decoded = await decode(data,key);
      cache = await localDraft(suffix,identity.device);
      const draft = await readDraft(data, decoded);
      personKey = key;
      auth = identity;
      $("who").textContent = name + "的工时";
      $("identity").reset();
      populate(data,decoded,draft);
    } catch (error) { alertUser(error.message); }
    finally { busy(false); }
  }

  const total = index => inputs.reduce((sum,row) => sum + units(row[index]), 0);
  const target = index => record.months[index].days * 100;
  const projectLabel = p => p.code + " · " + p.title;
  function updateMeta() {
    $("meta").textContent = projects.length + " 个项目 · 截止 " + stamp(record.deadline) + "（北京时间）";
    $("filter").hidden = projects.length < 3;
    if ($("filter").hidden) $("filter").value = "";
  }

  function displayDeparture(show) {
    const fixed = originalDeparture();
    $("departure").hidden = !show;
    $("employmentState").textContent = fixed ? fixed + " · 原表" : show ? "" : "在职，无需填写";
    $("changeDeparture").hidden = !!fixed;
    $("changeDeparture").textContent = show ? "改为在职" : "填写";
    $("changeDeparture").setAttribute("aria-expanded", String(show));
    $("changeDeparture").setAttribute("aria-label", show ? "清除离职时间，改为在职" : "填写离职时间");
  }

  function markDeparture() {
    const date = $("departure");
    changed();
    const invalid = !date.hidden && (!date.value || !date.validity.valid);
    date.setAttribute("aria-invalid", String(invalid));
    alertUser();
    calculate();
  }

  function showPicker() {
    if (!info || pending) return;
    if (projects.length - originalCount >= 20) return alertUser("每人最多添加 20 个项目。如需更多，请联系负责人。");
    alertUser();
    $("edit").hidden = true;
    $("picker").hidden = false;
    $("catalogSearch").value = "";
    $("custom").reset();
    $("customWarning").hidden = true;
    toggleCustom(false);
  }

  function toggleCustom(typing) {
    $("listPane").hidden = typing;
    $("customPane").hidden = !typing;
    if (!typing) searchCatalog();
    window.scrollTo(0,0);
    $(typing ? "customCode" : "catalogSearch").focus();
  }

  function searchCatalog(more = false) {
    if (!catalog) return;
    const q = canonical($("catalogSearch").value);
    const active = new Set(projects.map(p => canonical(p.code)));
    const matches = catalog.filter(p => !q || canonical(p.code).includes(q) || canonical(p.title).includes(q));
    const rank = p => canonical(p.code) === q ? -2 : active.has(canonical(p.code)) ? 1 :
      recentCodes.has(canonical(p.code)) ? -1 : 0;
    matches.sort((a,b) => rank(a) - rank(b));
    if (!more) {
      $("results").replaceChildren();
      shown = 0;
    }
    const end = Math.min(matches.length,shown + 20);
    for (; shown < end; shown++) {
      const p = matches[shown];
      const button = node("button");
      const desc = node("span");
      desc.append(node("span",p.code,"sub"), node("b",p.title));
      if (period(p)) desc.append(node("span",period(p),"sub"));
      button.disabled = active.has(canonical(p.code));
      button.append(desc,node("span",button.disabled ? "已添加" : recentCodes.has(canonical(p.code)) ? "常用" : "选择"));
      button.onclick = () => addProject(p);
      $("results").append(button);
    }
    $("resultsCount").textContent = matches.length ? "共 " + matches.length + " 个项目" : "未找到匹配项目";
    $("moreResults").hidden = shown >= matches.length;
  }

  function addProject(p, fromHistory = false) {
    if (pending || (fromHistory ? !recentOnly || !suggested.includes(p) : $("picker").hidden) ||
        projects.some(row => canonical(row.code) === canonical(p.code))) return;
    if (projects.length - originalCount >= 20) return alertUser("每人最多添加 20 个项目。如需更多，请联系负责人。");
    projects.push(p);
    inputs.push(record.months.map(() => ""));
    changed();
    $("filter").value = "";
    showEditor();
    focusEntry(projects.length - 1);
  }

  function enterProject(event) {
    event.preventDefault();
    const code = $("customCode").value.trim(), title = $("customTitle").value.trim();
    const start = $("customStart").value, end = $("customEnd").value;
    let message;
    if (!code || !title || /[\p{Cc}\p{Cf}]/u.test(code + title)) message = "请检查项目编号和名称，移除隐藏字符。";
    else if (projects.some(p => canonical(p.code) === canonical(code))) message = "已有相同编号，请直接填写已有项目。";
    else if (catalogCodes.has(canonical(code))) {
      $("catalogSearch").value = code;
      message = "编号已在项目清单中，点「返回项目清单」即可选择。";
    } else if (start && end && end < start) message = "结束时间不能早于开始时间。";
    if (message) {
      $("customWarning").hidden = false;
      $("customWarning").textContent = message;
      $("customWarning").scrollIntoView({block:"center"});
      return;
    }
    addProject({code,title,start,end});
  }

  function focusEntry(i) {
    const field = $("entries").children[i].querySelector("input");
    field.focus();
    field.scrollIntoView({block:"center"});
  }

  function removeProject(i) {
    if (i < originalCount || (inputs[i].some(v => v.trim()) &&
        !window.confirm("移除项目将清除它在全部月份的天数，确定移除吗？"))) return;
    projects.splice(i,1);
    inputs.splice(i,1);
    changed();
    alertUser();
    updateMeta();
    selectMonth(month);
  }

  function calculate() {
    const sums = record.months.map((_,j) => total(j));
    const sum = sums[month], delta = target(month) - sum;
    const invalid = sums.findIndex(n => !Number.isFinite(n) || n > 3100);
    const off = absent(record.months[month].key);
    const invalidDate = !$("departure").hidden && (!$("departure").value || !$("departure").validity.valid);
    $("periodHint").hidden = !(off || invalidDate);
    $("periodHint").textContent = invalidDate ? "请填写不早于入职时间的离职日期，仍在职请点「改为在职」。" :
      "本月不在任职期间，出勤请留空或填 0 天。";
    sums.forEach((value,j) => {
      const tab = $("months").children[j];
      const gap = target(j) - value, invalidValue = !Number.isFinite(value) || value > 3100;
      const outsidePeriod = absent(record.months[j].key);
      const detail = tab.querySelector("small");
      tab.querySelector("span").textContent = Number.isFinite(value) ? days(value) + " / " + record.months[j].days + " 天" : "请核对输入";
      detail.textContent = invalidValue ? "请核对" :
        outsidePeriod ? value ? "请清空出勤" : "不在任职期" :
        gap === 0 ? "已分配完" : (gap > 0 ? "还差 " : "多填 ") + days(Math.abs(gap)) + " 天";
      detail.classList.toggle("problem", invalidValue || (outsidePeriod ? value > 0 : gap < 0));
      const ratio = !Number.isFinite(value) ? 0 : target(j) ? Math.min(1,value / target(j)) : 1;
      tab.querySelector("i").style.setProperty("--ratio",ratio * 100 + "%");
      tab.setAttribute("aria-pressed", String(month === j));
    });
    for (let i = 0; i < projects.length; i++) {
      const item = $("entries").children[i];
      const value = units(inputs[i][month]);
      const remaining = target(month) - sum + value;
      const action = item.querySelector(".line button");
      item.querySelector("input").setAttribute("aria-invalid", String(!Number.isFinite(value) || !!(off && value > 0)));
      action.hidden = !!off;
      action.disabled = !(remaining >= 0 && remaining !== value);
      const title = delta === 0 ? "已分完" : remaining >= 0 ?
        (delta < 0 ? "减至 " : value > 0 ? "填至 " : "填余 ") + days(remaining) + " 天" : "填余";
      if (action.textContent !== title) action.textContent = title;
    }
    $("totals").classList.toggle("problem", invalid >= 0 || delta < 0);
    $("totals").textContent = invalid >= 0 ? label(record.months[invalid]) +
      (Number.isFinite(sums[invalid]) ? "合计不能超过 31 天" : "请输入 0 至 31 天，最多两位小数") :
      label(record.months[month]) + " · 合计 " + days(sum) + " 天 · " +
      (delta === 0 ? "已分配完" : delta > 0 ? "还差 " + days(delta) + " 天" : "多填 " + days(-delta) + " 天");
    if (invalidDate) $("totals").textContent = "请先核对离职时间";
    else if (off && invalid < 0) $("totals").textContent = label(record.months[month]) +
      (sum ? " · 任职期外请填 0 天" : " · 不在任职期");
    $("review").disabled = invalid >= 0;
    $("locate").hidden = invalid < 0;
    $("locate").onclick = () => {
      $("filter").value = "";
      selectMonth(invalid);
      const bad = inputs.findIndex(row => !Number.isFinite(units(row[invalid])));
      focusEntry(bad >= 0 ? bad : inputs.findIndex(row => units(row[invalid]) > 0));
    };
    $("enteredOnly").textContent = "已填 " + inputs.filter(row => row[month].trim()).length + " 项";
  }

  function prepareShortcuts() {
    enteredOnly = recentOnly = false;
    const key = record.months[month].key;
    let prior = -1;
    record.months.forEach((m,i) => {
      if (m.key < key && (prior < 0 || m.key > record.months[prior].key)) prior = i;
    });
    // Match within this form by row. Across tasks the organizer must have
    // explicitly provided a per-person list inside the authenticated infoBox.
    recentCodes = new Set();
    suggested = [];
    if (prior >= 0) {
      inputs.forEach((row,i) => {
        if (units(row[prior]) > 0) recentCodes.add(canonical(projects[i].code));
      });
    }
    previousLabel = recentCodes.size ? Number(record.months[prior].key.slice(-2)) + " 月项目" : "常用项目";
    if (!recentCodes.size && info && Array.isArray(info.recentProjectCodes)) {
      const active = new Set(projects.map(p => canonical(p.code)));
      for (const raw of info.recentProjectCodes) {
        if (typeof raw !== "string") continue;
        const code = canonical(raw), p = cache.catalogue.get(code);
        if (!p || recentCodes.has(code)) continue;
        recentCodes.add(code);
        if (!active.has(code)) suggested.push(p);
      }
    }
    $("filters").hidden = !recentCodes.size && projects.length < 3;
    $("recentOnly").hidden = !recentCodes.size;
    $("recentOnly").textContent = previousLabel + " · " + recentCodes.size + " 项";
    $("suggestions").replaceChildren();
    for (const p of suggested) {
      const choice = node("button");
      choice.append(node("span",projectLabel(p)),node("span","＋ 添加"));
      choice.onclick = () => addProject(p,true);
      $("suggestions").append(choice);
    }
  }

  function filterProjects() {
    const q = canonical($("filter").value);
    $("recentOnly").setAttribute("aria-pressed",String(recentOnly));
    $("enteredOnly").setAttribute("aria-pressed",String(enteredOnly));
    let count = 0;
    projects.forEach((p,i) => {
      const visible = canonical(projectLabel(p)).includes(q) &&
        (!recentOnly || recentCodes.has(canonical(p.code))) && (!enteredOnly || !!inputs[i][month].trim());
      $("entries").children[i].hidden = !visible;
      if (visible) count++;
    });
    $("suggestions").hidden = !recentOnly || !suggested.length;
    if (recentOnly) suggested.forEach((p,i) => {
      const visible = canonical(projectLabel(p)).includes(q);
      $("suggestions").children[i].hidden = !visible;
      if (visible) count++;
    });
    $("hint").textContent = recentOnly ? "只沿用项目，天数按本月实际出勤填写。" :
      "空白按 0 天计算，点「填余」分配当月剩余天数。";
    $("nothing").textContent = enteredOnly && !q ? "本月还没有填写记录，再点一次「已填」查看全部。" :
      "没有匹配项目，请检查关键词或筛选条件。";
    $("nothing").hidden = count > 0;
  }

  function selectMonth(index) {
    month = index;
    prepareShortcuts();
    $("next").hidden = index + 1 >= record.months.length;
    $("entries").replaceChildren();
    projects.forEach((p,i) => {
      const card = node("div", null, "card");
      const row = node("div", null, "line");
      const title = node("div", p.title, "title");
      const field = node("input");
      field.inputMode = "decimal";
      field.autocomplete = "off";
      field.maxLength = 16;
      field.enterKeyHint = "done";
      field.value = inputs[i][month];
      field.placeholder = "0";
      field.setAttribute("aria-label", label(record.months[month]) + " " + projectLabel(p) + " 出勤天数");
      field.oninput = () => {
        inputs[i][index] = field.value;
        changed();
        calculate();
      };
      const fill = node("button");
      fill.setAttribute("aria-label", "将当月剩余天数分配给 " + projectLabel(p));
      fill.onclick = () => {
        const remaining = target(index) - total(index) + units(field.value);
        if (remaining >= 0 && remaining <= 3100) {
          field.value = days(remaining);
          field.oninput();
        }
      };
      row.append(field, node("span","天"), fill);
      const head = node("div",null,"row");
      head.append(node("span",p.code,"sub"));
      if (i >= originalCount) {
        const remove = node("button","移除","remove");
        remove.setAttribute("aria-label","移除 " + projectLabel(p));
        remove.onclick = () => removeProject(i);
        head.append(node("span",manual(p) ? "手填 · 待核对" : "新增","added"),remove);
      }
      card.append(head,title);
      if (period(p)) {
        const warning = outside(record.months[index].key,p.start,p.end);
        card.append(node("p",period(p) + (warning ? " · 本月在项目期外" : ""),warning ? "dates warn" : "dates"));
      }
      card.append(row);
      $("entries").append(card);
    });
    calculate();
    filterProjects();
  }

  function showEditor() {
    alertUser();
    $("picker").hidden = true;
    $("edit").hidden = false;
    updateMeta();
    $("reviewPane").hidden = true;
    $("editorTitle").textContent = record.returned ? "退回重填" : "按月分配天数";
    $("months").replaceChildren();
    record.months.forEach((m,index) => {
      const tab = node("button",label(m));
      tab.append(node("span"),node("i"),node("small"));
      tab.onclick = () => {
        selectMonth(index);
        tab.scrollIntoView({inline:"nearest",block:"nearest"});
      };
      $("months").append(tab);
    });
    selectMonth(month);
    $("months").children[month].scrollIntoView({inline:"nearest",block:"nearest"});
    $("editorTitle").focus();
    window.scrollTo(0,0);
  }

  function readyForReview() {
    const date = $("departure");
    if (!date.hidden && (!date.value || !date.validity.valid)) {
      alertUser("离职时间不得早于入职时间，仍在职请点「改为在职」。");
      date.focus();
      return false;
    }
    for (const [j,m] of record.months.entries()) {
      if (absent(m.key) && total(j) > 0) {
        $("filter").value = "";
        selectMonth(j);
        alertUser(label(m) + "不在任职期间，请清空对应天数或核对入离职时间。");
        return false;
      }
    }
    for (let i = originalCount; i < projects.length; i++) {
      if (!inputs[i].some(v => units(v) > 0)) {
        $("filter").value = "";
        enteredOnly = recentOnly = false;
        filterProjects();
        const field = $("entries").children[i].querySelector("input");
        field.setAttribute("aria-invalid","true");
        alertUser("新增项目「" + projects[i].title + "」至少一个月需填写天数。如未参与，请移除该项目。");
        return false;
      }
    }
    return true;
  }

  function showReview(saved) {
    if (!saved && (pending || !readyForReview())) return;
    alertUser();
    $("edit").hidden = true;
    $("reviewPane").hidden = false;
    $("details").replaceChildren();
    $("done").hidden = !saved;
    $("check").hidden = $("reviewTitle").hidden = saved;
    $("employmentReview").hidden = !info;
    if (info) $("employmentReview").textContent = "入职时间 " + (info.joined || "未录入") +
      " · 离职时间 " + (departure() || "在职") + " · 新增 " + (projects.length - originalCount) + " 项";
    const deviations = [];
    let outsideCount = 0;
    const manualCount = projects.slice(originalCount).filter(manual).length;
    record.months.forEach((m,index) => {
      const sum = total(index);
      const card = node("section", null, "card");
      const summary = node("div",null,"row summary");
      summary.append(node("h2", label(m) + " · " + days(sum) + "\u00a0天"));
      if (!saved) {
        const amend = node("button","修改本月");
        amend.setAttribute("aria-label","修改 " + label(m));
        amend.onclick = () => {
          if (pending || submissionState !== "ready") return;
          month = index;
          $("filter").value = "";
          showEditor();
        };
        summary.append(amend);
      }
      card.append(summary);
      const count = inputs.filter(v => units(v[index]) > 0).length;
      card.append(node("p", "原表 " + m.days + " 天 · " + count + " 项有出勤 · 其余为 0 天"));
      if (sum !== target(index)) deviations.push(label(m));
      projects.forEach((p,i) => {
        const n = units(inputs[i][index]);
        if (!n) return;
        const item = node("div",null,"row");
        const caption = node("span",projectLabel(p));
        if (i >= originalCount) caption.append(node("p",manual(p) ? "手填 · 待核对" : "新增项目"));
        if (outside(m.key,p.start,p.end)) {
          outsideCount++;
          caption.append(node("p","项目期外 · " + period(p),"warn"));
        }
        item.append(caption,node("b",days(n) + " 天"));
        card.append(item);
      });
      $("details").append(card);
    });
    const warnings = [];
    if (deviations.length) warnings.push(deviations.join("、") + "的合计与核对天数不同。");
    if (outsideCount) warnings.push("有 " + outsideCount + " 笔出勤在项目期外。");
    if (manualCount) warnings.push("有 " + manualCount + " 个手填项目需负责人核对。");
    $("agreement").hidden = !warnings.length;
    $("reason").textContent = warnings.join("") + "我已核对，确认按实际出勤提交。";
    $("confirm").checked = false;
    reviewControls();
    if (saved) {
      $("receipt").textContent = record.months.length + " 个月的工时已计入部门汇总。";
      $("receipt").append(node("br"), node("span",stamp(record.submittedAt) + "（北京时间）","sub"));
      $("done").querySelector("h2").focus();
    } else {
      $("reviewTitle").focus();
    }
    window.scrollTo(0,0);
  }

  // A timeout may occur after a successful write. Re-read only; never replay a POST automatically.
  async function reconcile() {
    if (pending || submissionState !== "verify") return;
    busy(true);
    try {
      const data = await request("form", auth);
      if (data.box !== record.box) throw new Error("无法核对本人项目，请重新打开链接。");
      const decoded = await decode(data,personKey);
      if (data.version === record.version && data.returned === record.returned && !info && decoded.employment) {
        // A manager upgraded the task while this browser was open. The original
        // row order, identity and submission are unchanged, so retain the draft.
        const draft = inputs, index = month;
        populate(data,decoded);
        inputs = draft;
        month = index;
        changed();
        showEditor();
        alertUser("已启用新增项目和离职填报，原有输入已保留。请核对后提交。");
      } else if (data.version === record.version && data.returned === record.returned && !!data.infoBox === !!info) {
        submissionState = "ready";
        alertUser("尚未收到本次提交，已保留填写内容。核对后可再次提交。");
      } else if (window.confirm("服务器记录已有变化。要载入最新记录并替换本页填写内容吗？")) {
        populate(data,decoded);
      }
    } catch (error) {
      if (error.status === 410) {
        submissionState = "closed";
        clearDraft();
      }
      alertUser(error.message, submissionState === "verify");
    }
    finally { busy(false); }
  }

  async function submit() {
    if (pending || submissionState !== "ready" || $("send").disabled || $("check").hidden || $("reviewPane").hidden) return;
    alertUser();
    busy(true);
    try {
      const values = inputs.map(row => row.map(raw => units(raw) / 100));
      const extras = info ? await sealExtras() : {};
      const data = await request("submit", { ...auth, ...extras, version:record.version, values, confirm:$("confirm").checked });
      if (!validForm(data, projects.length) || data.box !== record.box || !data.submittedAt ||
          data.returned || data.version <= record.version) throw new Error("未能确认提交结果，请先核对状态。");
      if (data.extrasBox !== extras.extrasBox) throw new Error("提交后数据不一致，请核对最新记录。");
      populate(data,await decode(data,personKey));
    } catch (error) {
      const uncertain = !error.status || error.status >= 500;
      if (error.status === 410) {
        submissionState = "closed";
        clearDraft();
      }
      else if (uncertain || error.status === 409) submissionState = "verify";
      alertUser(uncertain ? "提交结果未确认，请先核对提交状态。" : error.message, submissionState === "verify");
    } finally { busy(false); }
  }

  if (!id || !/^[a-f0-9]{64}$/.test(secret)) {
    $("login").hidden = true;
    alertUser("填报链接不完整。请复制群消息中的完整链接（含 # 和后面的内容），在浏览器中打开，或请负责人重新分享。");
    return;
  }
  if (!window.crypto || !crypto.subtle || !window.TextEncoder || !window.AbortController) {
    $("login").hidden = true;
    alertUser("当前浏览器不支持安全填报，请更新微信，或复制完整链接到系统浏览器打开。");
    return;
  }
  pruneDrafts();
  $("identity").onsubmit = openForm;
  $("open").disabled = false;
  $("exit").onclick = sessionReset;
  $("next").onclick = () => {
    if (month + 1 >= record.months.length) return;
    $("filter").value = "";
    selectMonth(month + 1);
    const tab = $("months").children[month];
    tab.focus();
    tab.scrollIntoView({inline:"nearest",block:"start"});
  };
  $("filter").oninput = filterProjects;
  $("discardDraft").onclick = discardDraft;
  $("recentOnly").onclick = () => {
    enteredOnly = false;
    recentOnly = !recentOnly;
    $("filter").value = "";
    filterProjects();
  };
  $("enteredOnly").onclick = () => {
    recentOnly = false;
    enteredOnly = !enteredOnly;
    $("filter").value = "";
    filterProjects();
  };
  $("changeDeparture").onclick = () => {
    if (originalDeparture()) return;
    const show = $("departure").hidden;
    if (!show) $("departure").value = "";
    displayDeparture(show);
    markDeparture();
    if (show) $("departure").focus();
  };
  $("departure").oninput = $("departure").onchange = markDeparture;
  $("addProject").onclick = showPicker;
  $("cancelPicker").onclick = showEditor;
  $("showCustom").onclick = () => toggleCustom(true);
  $("custom").onsubmit = enterProject;
  $("backToList").onclick = () => toggleCustom(false);
  $("catalogSearch").oninput = () => searchCatalog();
  $("moreResults").onclick = () => searchCatalog(true);
  if (window.visualViewport) {
    const viewport = window.visualViewport;
    const adapt = () => document.body.classList.toggle("typing",viewport.height < window.innerHeight - 120);
    viewport.addEventListener("resize",adapt);
    adapt();
  }
  $("review").onclick = () => showReview(false);
  $("modify").onclick = $("back").onclick = showEditor;
  $("confirm").onchange = reviewControls;
  $("send").onclick = submit;
  $("reload").onclick = reconcile;
  window.addEventListener("beforeunload", event => {
    if (dirty && !pending && !cache?.saved && submissionState !== "closed") {
      event.preventDefault();
      event.returnValue = "";
    }
  });
  window.addEventListener("pageshow", event => { if (event.persisted) location.reload(); });
})();
`;
