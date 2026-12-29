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
  --bg:#f2f5f9; --surface:#fff; --ink:#142740; --muted:#53667a; --line:#d6e0ea;
  --accent:#006859; --soft:#ddf3ec; --positive:#006859; --action:#006859;
  --warn:#943e13; --notice:#fff1df; --focus:#1b69cf;
  font:100%/1.5 -apple-system,BlinkMacSystemFont,"PingFang SC","Microsoft YaHei",sans-serif;
  background:var(--bg); color:var(--ink); font-variant-numeric:tabular-nums;
}
@media(prefers-color-scheme:dark){
  :root { --bg:#10161f; --surface:#1b2531; --ink:#f3f8ff; --muted:#b6c4d5; --line:#405266;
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
#who {font-weight:600;}
#meta {margin:.2rem 0 .85rem;}
#months {display:flex; gap:.55rem; overflow:auto; padding:.4rem 4px; margin:0 -4px; scroll-padding-inline:4px;}
#months button {background:var(--surface); color:var(--muted); text-align:left; border:1px solid var(--line); padding:.65rem .8rem; flex:1 0 8.1rem;}
#months button[aria-pressed=true] {background:var(--soft); border-color:var(--accent); color:var(--accent); box-shadow:inset 0 0 0 1px var(--accent);}
#months span {display:block; font-size:.86rem; margin-top:.25rem; font-weight:500;}
#employment {margin:0 0 1.1rem; padding:.85rem 1rem;}
#employment .row + .row {margin-top:.55rem; padding-top:.55rem; border-top:1px solid var(--line);}
#employment button {background:var(--soft); padding:.45rem .9rem;}
#employment label {font-weight:600;}
#departure {margin-top:.55rem;}
#periodHint {margin-top:.55rem;}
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

#hint,#nothing {margin-top:.7rem;}
#entries .card {margin-top:.65rem;}
#entries .title {font-weight:600; margin:.25rem 0 .7rem;}
#entries .line {display:flex; flex-wrap:wrap; gap:.55rem; align-items:center;}
#entries .line input {flex:1 1 6rem; font-weight:600;}
#entries .line button {font-size:.9rem; background:var(--soft); flex:0 1 auto;}
#entries input {scroll-margin-block:6rem 12rem;}
#totals {font-size:.9rem; font-weight:600; color:var(--accent); flex:1 1 11rem;}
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
 <div class="brand"><img src="${cover}" width="31" height="31" alt="">Yong · 部门工作台</div>
 <button id="exit" hidden>切换人员</button>
</header>
<noscript>请启用 JavaScript 后重新打开填报链接。</noscript>
<section id="login">
 <h1>工时填报</h1>
 <p>核对身份后填写各月出勤。缺少项目可点「添加项目」，已离职请填写离职时间。</p>
 <form id="identity" class="card" method="post" autocomplete="off">
  <label>姓名<input id="name" required maxlength="80" placeholder="请输入姓名" enterkeyhint="next"></label>
  <label>员工编号<input id="employee" required maxlength="80" autocapitalize="off" spellcheck="false" placeholder="请输入完整工号，保留开头的 0" enterkeyhint="go"></label>
  <button class="primary" id="open" disabled>查看我的项目</button>
 </form>
</section>
<div id="status" class="alert" role="alert" tabindex="-1" hidden></div>
<button id="reload" class="secondary" hidden>重新核对提交状态</button>
<p id="privacy"><strong>仅供部门内部使用。</strong>请妥善保管链接，勿转发给无关人员。提交后请用同一设备和浏览器修改，换机请联系负责人退回。</p>
<section id="task" hidden>
 <h1 id="who"></h1>
 <p id="meta"></p>
 <section id="edit" hidden>
  <div class="card" id="employment" hidden>
   <div class="row"><span>入职时间</span><span id="joined"></span></div>
   <div class="row">
    <label for="departure">离职时间</label>
    <span class="sub" id="employmentState"></span>
    <button id="changeDeparture" aria-controls="departure">填写</button>
   </div>
   <input type="date" id="departure" hidden autocomplete="off" max="2099-12-31">
  </div>
  <h2 id="editorTitle" tabindex="-1">分配出勤天数</h2>
  <div id="months" role="group" aria-label="选择填报月份"></div>
  <p id="periodHint" role="status" hidden></p>
  <div id="projectActions">
   <input type="search" id="filter" hidden aria-label="筛选我的项目" placeholder="搜索我的项目" autocomplete="off">
   <button id="addProject" hidden>＋ 添加项目</button>
  </div>
  <p id="legacy" hidden>如需新增项目或填写离职时间，请发起人在原任务点「启用新项目与离职填报」，然后重新打开原链接。</p>
  <p id="hint">空白按 0 天计算，点「填余」分配当月剩余天数。</p>
  <div id="entries"></div>
  <p id="nothing" hidden>没有匹配的项目，试试其他关键词。</p>
  <div class="dock">
   <div class="row"><div id="totals" aria-live="polite"></div><button id="next" hidden>下一月 ›</button></div>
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

  async function sealExtras() {
    const additions = projects.slice(originalCount);
    const payload = JSON.stringify({departure:departure(),additions});
    const iv = crypto.getRandomValues(new Uint8Array(12));
    const bytes = await crypto.subtle.encrypt({name:"AES-GCM",iv}, personKey, new TextEncoder().encode(payload));
    const packed = new Uint8Array(12 + bytes.byteLength);
    packed.set(iv);
    packed.set(new Uint8Array(bytes),12);
    return {addedCount:additions.length, extrasBox:btoa(String.fromCharCode(...packed))};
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
    if (pending || (dirty && !window.confirm("切换后将清除未提交的填写内容，继续吗？"))) return;
    auth = record = projects = inputs = personKey = info = catalog = catalogCodes = null;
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
    for (const id of ["months","entries","details"]) $(id).replaceChildren();
    $("exit").hidden = $("task").hidden = true;
    $("login").hidden = $("privacy").hidden = false;
    alertUser();
    window.scrollTo(0,0);
  }

  function populate(data, decoded) {
    submissionState = "ready";
    record = data;
    info = decoded.employment;
    catalog = decoded.list;
    catalogCodes = new Set(catalog.map(p => canonical(p.code)));
    originalCount = decoded.original;
    projects = decoded.all;
    $("departure").value = decoded.date;
    $("departure").removeAttribute("aria-invalid");
    if (info) {
      $("departure").min = info.joined || "1900-01-01";
      $("joined").textContent = info.joined || "原表未录入";
      displayDeparture(!!decoded.date && !info.departure);
    }
    $("employment").hidden = $("addProject").hidden = !info;
    $("legacy").hidden = !!info;
    $("picker").hidden = true;
    inputs = projects.map((_,i) => data.months.map((_,j) =>
      data.values && data.values[i][j] !== 0 ? String(data.values[i][j]) : ""));
    month = 0;
    dirty = false;
    updateMeta();
    $("login").hidden = $("privacy").hidden = true;
    $("task").hidden = $("exit").hidden = false;
    $("filter").value = "";
    if (record.submittedAt && !record.returned) showReview(true);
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
      personKey = key;
      auth = identity;
      $("who").textContent = name + "的工时";
      $("identity").reset();
      populate(data,decoded);
    } catch (error) { alertUser(error.message); }
    finally { busy(false); }
  }

  const total = index => inputs.reduce((sum,row) => sum + units(row[index]), 0);
  const target = index => record.months[index].days * 100;
  const projectLabel = p => p.code + " · " + p.title;
  function updateMeta() {
    $("meta").textContent = projects.length + " 个项目 · 截止 " + stamp(record.deadline) + "（北京时间）";
    $("filter").hidden = projects.length < 6;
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
    dirty = true;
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
    const rank = p => canonical(p.code) === q ? -1 : Number(active.has(canonical(p.code)));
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
      button.append(desc,node("span",button.disabled ? "已添加" : "选择"));
      button.onclick = () => addProject(p);
      $("results").append(button);
    }
    $("resultsCount").textContent = matches.length ? "共 " + matches.length + " 个项目" : "未找到匹配项目";
    $("moreResults").hidden = shown >= matches.length;
  }

  function addProject(p) {
    if ($("picker").hidden || projects.some(row => canonical(row.code) === canonical(p.code))) return;
    projects.push(p);
    inputs.push(record.months.map(() => ""));
    dirty = true;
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
    dirty = true;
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
      const info = tab.querySelector("span");
      info.textContent = Number.isFinite(value) ? days(value) + " / " + record.months[j].days + " 天" : "请核对输入";
      info.classList.toggle("problem", value !== target(j));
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
      action.textContent = delta === 0 ? "已分完" : remaining >= 0 ?
        (value > 0 ? "填至 " : "填余 ") + days(remaining) + " 天" : "填余";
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
  }

  function filterProjects() {
    const q = $("filter").value.trim().toLowerCase();
    let count = 0;
    projects.forEach((p,i) => {
      const visible = projectLabel(p).toLowerCase().includes(q);
      $("entries").children[i].hidden = !visible;
      if (visible) count++;
    });
    $("nothing").hidden = count > 0;
  }

  function selectMonth(index) {
    month = index;
    $("next").hidden = index + 1 >= record.months.length;
    $("entries").replaceChildren();
    projects.forEach((p,i) => {
      const card = node("div", null, "card");
      const row = node("div", null, "line");
      const title = node("div", p.title, "title");
      const field = node("input");
      field.inputMode = "decimal";
      field.autocomplete = "off";
      field.value = inputs[i][month];
      field.placeholder = "0";
      field.setAttribute("aria-label", label(record.months[month]) + " " + projectLabel(p) + " 出勤天数");
      field.oninput = () => {
        inputs[i][index] = field.value;
        dirty = true;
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
    $("editorTitle").textContent = record.returned ? "已退回，请重新填写全部月份" : "分配出勤天数";
    $("months").replaceChildren();
    record.months.forEach((m,index) => {
      const tab = node("button",label(m));
      tab.append(node("span"));
      tab.onclick = () => selectMonth(index);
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
      card.append(node("h2", label(m) + " · " + days(sum) + "\u00a0天"));
      const count = inputs.filter(v => units(v[index]) > 0).length;
      card.append(node("p", "核对天数 " + m.days + " 天 · " + count + " 个项目有出勤，其余按 0 天计算"));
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
      $("receipt").textContent = stamp(record.submittedAt) + "（北京时间）已计入部门汇总。";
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
        dirty = true;
        showEditor();
        alertUser("已启用新增项目和离职填报，原有输入已保留。请核对后提交。");
      } else if (data.version === record.version && data.returned === record.returned && !!data.infoBox === !!info) {
        submissionState = "ready";
        alertUser("尚未收到本次提交，已保留填写内容。核对后可再次提交。");
      } else if (window.confirm("服务器记录已有变化。要载入最新记录并替换本页填写内容吗？")) {
        populate(data,decoded);
      }
    } catch (error) {
      if (error.status === 410) submissionState = "closed";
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
      if (error.status === 410) submissionState = "closed";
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
    if (dirty && !pending) {
      event.preventDefault();
      event.returnValue = "";
    }
  });
  window.addEventListener("pageshow", event => { if (event.persisted) location.reload(); });
})();
`;
