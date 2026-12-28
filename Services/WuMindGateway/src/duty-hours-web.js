// Employee view served by the test Worker. The invite fragment never belongs
// in requests, analytics, log messages or persistent browser storage.
export function dutyHoursPage() {
  const nonce = crypto.randomUUID().replaceAll("-", "");
  return new Response(`<!doctype html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<meta name="color-scheme" content="light dark">
<title>工时填报 · Yong</title>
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
#filter {margin-top:.6rem;}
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
@media(max-height:510px) { .dock {position:static;} }
@media(min-width:500px){ main {padding-inline:24px;} }
</style>
</head>
<body>
<main>
<header class="row">
 <div class="brand"><svg viewBox="0 0 32 32" width="31" height="31" aria-hidden="true" fill="none">
  <rect width="32" height="32" rx="9" fill="var(--action)"/><path d="M9 12h14M12 7v4m8-4v4M9 9h14v15H9zM13 18l2 2 4-4" stroke="#fff" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"/>
 </svg>Yong · 部门工作台</div>
 <button id="exit" hidden>切换人员</button>
</header>
<noscript>请启用 JavaScript 后重新打开填报链接。</noscript>
<section id="login">
 <h1>工时填报</h1>
 <p>填写本人信息，查看分配给你的项目。</p>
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
  <h2 id="editorTitle" tabindex="-1">分配出勤天数</h2>
  <div id="months" role="group" aria-label="选择填报月份"></div>
  <p id="hint">空白按 0 天计算，最多两位小数。点「填余」把当月余数分给该项目。</p>
  <input type="search" id="filter" hidden aria-label="筛选项目" placeholder="搜索项目名称或编号" autocomplete="off">
  <div id="entries"></div>
  <p id="nothing" hidden>没有匹配的项目，试试其他关键词。</p>
  <div class="dock">
   <div class="row"><div id="totals" aria-live="polite"></div><button id="next" hidden>下一月 ›</button></div>
   <button id="review" class="primary">核对全部月份</button>
  </div>
 </section>
 <section id="reviewPane" hidden>
  <div id="done" class="card" hidden role="status">
   <h2 tabindex="-1">已提交</h2>
   <p id="receipt"></p>
   <button id="modify" class="secondary">修改填报</button>
  </div>
  <h2 id="reviewTitle" tabindex="-1">核对出勤天数</h2>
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
    "Content-Security-Policy": "default-src 'none'; connect-src 'self'; frame-ancestors 'none'; form-action 'none'; base-uri 'none'; script-src 'nonce-" + nonce + "'; style-src 'nonce-" + nonce + "'",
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

  async function unlock(box, suffix) {
    try {
      const data = Uint8Array.from(atob(box), c => c.charCodeAt(0));
      const key = await crypto.subtle.importKey("raw", await digest("key:" + suffix), "AES-GCM", false, ["decrypt"]);
      const bytes = await crypto.subtle.decrypt({name:"AES-GCM", iv:data.slice(0,12)}, key, data.slice(12));
      const rows = JSON.parse(new TextDecoder().decode(bytes));
      if (!Array.isArray(rows) || !rows.length ||
          !rows.every(r => typeof r.title === "string" && typeof r.code === "string")) throw new Error();
      return rows;
    } catch {
      throw new Error("未能打开项目清单，请核对姓名、工号和原始链接。");
    }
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

  function busy(value) {
    pending = value;
    for (const item of ["open","exit","send","back","reload","confirm","name","employee"]) $(item).disabled = value;
    $("open").textContent = value ? "正在核对…" : "查看我的项目";
    $("send").textContent = value ? "正在核对…" : "确认提交";
    $("send").disabled = pending || (!$("agreement").hidden && !$("confirm").checked);
  }

  function sessionReset() {
    if (pending || (dirty && !window.confirm("切换后将清除未提交的填写内容，继续吗？"))) return;
    auth = record = projects = inputs = null;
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

  function populate(data) {
    record = data;
    inputs = projects.map((_,i) => data.months.map((_,j) =>
      data.values && data.values[i][j] !== 0 ? String(data.values[i][j]) : ""));
    month = 0;
    dirty = false;
    $("meta").textContent = projects.length + " 个项目 · 截止 " + stamp(record.deadline) + "（北京时间）";
    $("login").hidden = $("privacy").hidden = true;
    $("task").hidden = $("exit").hidden = false;
    $("filter").hidden = projects.length < 6;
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
      const rows = await unlock(data.box, suffix);
      if (!validForm(data, rows.length)) throw new Error("项目和月份没有匹配，请联系负责人核对。");
      projects = rows;
      auth = identity;
      $("who").textContent = name + "的工时";
      $("identity").reset();
      populate(data);
    } catch (error) { alertUser(error.message); }
    finally { busy(false); }
  }

  const total = index => inputs.reduce((sum,row) => sum + units(row[index]), 0);
  const target = index => record.months[index].days * 100;
  const projectLabel = p => p.code + " · " + p.title;
  function calculate() {
    const sums = record.months.map((_,j) => total(j));
    const sum = sums[month], delta = target(month) - sum;
    const invalid = sums.findIndex(n => !Number.isFinite(n) || n > 3100);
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
      const action = item.querySelector("button");
      item.querySelector("input").setAttribute("aria-invalid", String(!Number.isFinite(value)));
      action.disabled = !(remaining >= 0 && remaining !== value);
      action.textContent = delta === 0 ? "已分完" : remaining >= 0 ? "填余 " + days(remaining) + " 天" : "填余";
    }
    $("totals").classList.toggle("problem", invalid >= 0 || delta < 0);
    $("totals").textContent = invalid >= 0 ? label(record.months[invalid]) +
      (Number.isFinite(sums[invalid]) ? "合计不能超过 31 天" : "请输入 0 至 31 天，最多两位小数") :
      label(record.months[month]) + " · 合计 " + days(sum) + " 天 · " +
      (delta === 0 ? "已分配完" : delta > 0 ? "还差 " + days(delta) + " 天" : "多填 " + days(-delta) + " 天");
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
      card.append(node("div", p.code, "sub"), title, row);
      $("entries").append(card);
    });
    calculate();
    filterProjects();
  }

  function showEditor() {
    alertUser();
    $("edit").hidden = false;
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

  function showReview(saved) {
    if (pending && !saved) return;
    alertUser();
    $("edit").hidden = true;
    $("reviewPane").hidden = false;
    $("details").replaceChildren();
    $("done").hidden = !saved;
    $("check").hidden = $("reviewTitle").hidden = saved;
    const deviations = [];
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
        item.append(node("span",projectLabel(p)),node("b",days(n) + " 天"));
        card.append(item);
      });
      $("details").append(card);
    });
    $("agreement").hidden = !deviations.length;
    $("reason").textContent = deviations.join("、") + "的合计与核对天数不同。我已核对，确认按实际出勤提交。";
    $("confirm").checked = false;
    $("send").disabled = deviations.length > 0;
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
    if (pending) return;
    busy(true);
    try {
      const data = await request("form", auth);
      if (!validForm(data, projects.length) || data.box !== record.box) throw new Error("无法核对本人项目，请重新打开链接。");
      if (data.version === record.version && data.returned === record.returned) {
        alertUser("尚未收到本次提交，已保留填写内容。核对后可再次提交。");
      } else if (window.confirm("服务器记录已有变化。要载入最新记录并替换本页填写内容吗？")) {
        populate(data);
      }
    } catch (error) { alertUser(error.message, true); }
    finally { busy(false); }
  }

  async function submit() {
    if (pending || $("send").disabled || $("check").hidden || $("reviewPane").hidden) return;
    alertUser();
    busy(true);
    try {
      const values = inputs.map(row => row.map(raw => units(raw) / 100));
      const data = await request("submit", { ...auth, version:record.version, values, confirm:$("confirm").checked });
      if (!validForm(data, projects.length) || data.box !== record.box || !data.submittedAt ||
          data.returned || data.version <= record.version) throw new Error("未能确认提交结果，请先核对状态。");
      populate(data);
    } catch (error) {
      const uncertain = !error.status || error.status >= 500;
      alertUser(uncertain ? "提交结果未确认，请先核对提交状态。" : error.message, uncertain || error.status === 409);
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
  $("review").onclick = () => showReview(false);
  $("modify").onclick = $("back").onclick = showEditor;
  $("confirm").onchange = () => { $("send").disabled = pending || !$("confirm").checked; };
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
