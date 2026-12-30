// Employee view served by the test Worker. The invite fragment never belongs
// in requests, analytics, log messages or persistent browser storage.
export const dutyHoursCoverPath = "/hours/cover-v2.png";

// Decorative graphics stay entirely local. User-provided text only enters DOM text nodes.
const horizon = (moving = false) => `<svg aria-hidden="true" class="horizon" viewBox="0 0 360 52" preserveAspectRatio="none">
  <path class="base" d="M0 49Q180 -21 360 49V52H0Z"/>
  <path fill="none" stroke="var(--rim)" stroke-width="5" opacity=".22" d="M0 49Q180 -21 360 49"/>
  <path fill="none" stroke="var(--rim)" stroke-width="1.5" d="M0 49Q180 -21 360 49"/>
  <g ${moving ? 'id="beacon"' : ''} transform="translate(273 23.34)" fill="var(--point)">
   <ellipse rx="26" ry="10" opacity=".12"/><ellipse rx="12" ry="6" opacity=".32"/><circle r="3.6"/>
  </g>
</svg>`;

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
  --bg:#fbfcff; --surface:#eef3fb; --ink:#151831; --muted:#596480; --line:#dde3f0;
  --accent:#304fbf; --soft:#e7eeff; --positive:#096951; --action:#3056c9; --on:#fff;
  --warn:#914309; --notice:#fff2df; --focus:#2b54eb; --error:#af2544; --edge:#7986a6;
  --sky:linear-gradient(125deg,#e8f3ff,#e6edff 60%,#e9ecfc); --star:#fff;
  --ray:#a9bcff; --rim:#688eff; --point:#ffa953; --track:#d3daf0;
  --island:#fff; --blue:#4d60d8;
  --violet:#774db7; --lilac:#f0e9ff; --jade:#187678; --sea:#e2f6f4;
  color-scheme:light dark;
  font:100%/1.5 -apple-system,BlinkMacSystemFont,"PingFang SC","Microsoft YaHei",sans-serif;
  background:var(--bg); color:var(--ink); font-variant-numeric:tabular-nums;
}
@media(prefers-color-scheme:dark){
  :root {
    --bg:#0e172a; --surface:#1b243c; --ink:#f2f4ff; --muted:#adb9d4; --line:#2b3650;
    --accent:#b4c5ff; --soft:#233158; --positive:#82e5bb; --action:#b4c5ff; --on:#101e49;
    --warn:#ffc381; --notice:#3e2d24; --focus:#aacfff; --error:#ffa1b0; --edge:#7987ab;
    --sky:linear-gradient(155deg,#131e35,#23355e 80%,#2c4170); --star:#adcbff;
    --ray:#566cf1; --rim:#9ac6ff; --point:#ffdbab; --track:#394568;
    --island:#151d30; --blue:#acc2ff;
    --violet:#d6b7ff; --lilac:#35294d; --jade:#94dfd4; --sea:#1b373e;
  }
}
* {box-sizing:border-box; min-width:0;}
[hidden] {display:none!important;}
button {-webkit-tap-highlight-color:transparent;}
html {scroll-padding-block:1rem 10rem;}
body, h1,h2,p {margin:0;}
body {overflow-wrap:anywhere; isolation:isolate;}
body::before {content:""; position:absolute; inset:0 0 auto; z-index:-1; height:18rem;
  background:linear-gradient(transparent,var(--bg)),var(--sky); pointer-events:none;}
main {margin:auto; max-width:42rem; padding:max(14px,env(safe-area-inset-top)) max(5.3vw,16px) max(24px,env(safe-area-inset-bottom));}
p,.sub {color:var(--muted); font-size:.89rem;}
button,input {font:inherit; color:inherit; border-radius:15px;}
button {min-height:44px; cursor:pointer; background:none; border:0; color:var(--accent); font-weight:600; padding:.55rem .7rem; touch-action:manipulation;}
button:active {opacity:.72;}
button:disabled {opacity:.57; cursor:default;}
button.primary {color:var(--on); background:var(--action); width:100%; min-height:52px; border-radius:28px; font-size:1.05rem; box-shadow:0 6px 20px #4354d322;}
button.secondary {background:var(--soft); width:100%; margin-top:.75rem; min-height:48px; border-radius:26px;}
button.circle {padding:0; display:inline-grid; place-items:center; min-width:44px; height:44px; flex-shrink:0; border-radius:50%; background:var(--surface); color:var(--ink);}
svg {vertical-align:middle; flex-shrink:0;}
input:not([type=checkbox]) {width:100%; min-height:48px; display:block; background:var(--bg); padding:.75rem .85rem; border:1px solid var(--edge); font-size:max(16px,1rem);}
input::placeholder {color:var(--muted); opacity:1;}
input[aria-invalid=true] {border-color:var(--error);}
input[type=checkbox] {accent-color:var(--action); width:1.4rem; height:1.4rem; flex-shrink:0;}
:focus-visible {outline:3px solid var(--focus); outline-offset:1px;}
h1 {font-size:2rem; line-height:1.25; margin:.55rem 0 .35rem; letter-spacing:-.035em;}
h2 {font-size:1.25rem; line-height:1.4;}
h2:focus {outline:none;}
.row {display:flex; flex-wrap:wrap; gap:.5rem; justify-content:space-between; align-items:center;}
.brand {display:flex; align-items:center; gap:.6rem; color:var(--ink); font-weight:600; font-size:1rem;}
.brand img {border-radius:9px;}
#exit {padding-inline:0; font-size:.9rem;}
.card {background:var(--surface); border-radius:21px; padding:1rem; margin-top:1rem;}
#login,#restore,#opening {max-width:29rem; margin:clamp(18px,5vh,48px) auto 0;}
#login .intro {position:relative; isolation:isolate; overflow:hidden; border-radius:24px; padding:1.25rem 1.25rem 3.2rem; background:var(--sky);}
#login .intro p {color:var(--ink);}
#login form {margin:1.55rem 0 .6rem;}
#login label {display:block; margin-bottom:1.2rem; font-weight:600;}
#login input {margin-top:.45rem; font-weight:400;}
#restore h1 {font-size:1.45rem;}
#restore textarea {display:block; width:100%; resize:vertical; border:1px solid var(--edge); border-radius:15px;
  font:inherit; font-size:max(1rem,16px); background:var(--bg); color:var(--ink); padding:.75rem; margin:.9rem 0;
  -webkit-text-security:disc;}
#restore p {margin-top:.8rem;}
#privacy {max-width:29rem; margin:1rem auto; font-size:.84rem; color:var(--muted);}
#privacy strong {color:var(--ink);}
.alert {margin:.8rem 0; padding:.85rem; color:var(--warn); background:var(--notice); border-radius:15px;}
#who {font-size:1.07rem;}
#meta {font-size:.83rem; margin:.2rem 0 .8rem;}
#draftBox {display:flex; flex-wrap:wrap; align-items:center; justify-content:space-between; gap:.25rem; color:var(--accent); font-size:.83rem;}
#draftBox button {font-size:.85rem; padding:.25rem 0;}
#draftBox.failed {color:var(--warn);}
#editorTitle {font-size:1.05rem; margin:.6rem 0;}
#hero {position:relative; isolation:isolate; display:flex; align-items:center; justify-content:space-between; gap:8px; overflow:hidden;
  background:var(--sky); border-radius:24px; padding:1rem 5% 2.85rem;}
#heroCopy {flex:1;}
#hero {container-type:inline-size;}
@container(max-width:15rem){
  #hero #dial {width:35%;}
  #hero #dialLabels {font-size:.53rem;}
  #hero #remaining {font-size:1rem;}
  #hero #remaining b {font-size:1.1em;}
  #hero #openMonths {font-size:.83rem;}
}
#openMonths {font-size:1rem; padding-inline:0; color:var(--ink); text-align:left;}
#openMonths:disabled {opacity:1;}
#openMonths[aria-expanded=true] svg {transform:rotate(180deg);}
#remaining {font-size:clamp(1.32rem,6.6vw,2rem); font-weight:650; line-height:1.35; letter-spacing:-.025em;}
#remaining b {color:var(--accent); font-size:1.35em; font-weight:650;}
#remaining.problem,#remaining.problem b {color:var(--warn);}
#heroCopy p {font-size:.79rem; margin-top:.4rem; color:var(--ink);}
#dial {width:39%; max-width:8.5rem; position:relative; flex-shrink:0;}
#dial>svg {display:block; width:100%; height:auto; transform:rotate(-90deg);}
#dialLabels {position:absolute; inset:0; display:flex; flex-direction:column; align-items:center; justify-content:center; gap:.03em; color:var(--muted); font-size:clamp(.68rem,3.1vw,1rem); line-height:1.28;}
#dialLabels b {color:var(--ink); font-size:1.7em; line-height:1.1; letter-spacing:-.035em;}
#dialTrack {stroke:var(--track);}
#dialTicks {stroke:var(--bg); opacity:.8;}
.horizon {position:absolute; z-index:-1; bottom:0; left:0; width:100%; height:3.4rem; overflow:visible; pointer-events:none;}
.horizon .base {fill:var(--bg);}
#hero::before,#login .intro::before {content:""; pointer-events:none; position:absolute; inset:0; z-index:-2;
  background:radial-gradient(ellipse 75% 40% at 55% 105%,var(--ray),transparent),
    radial-gradient(1px 1px at 11% 83%,var(--star),transparent) 0 0/71px 66px,
    radial-gradient(1px 1px at 47% 14%,var(--star),transparent) 0 0/56px 45px;}
.monthStrip {display:flex; gap:.4rem; overflow-x:auto; padding:.3rem 0 .4rem; max-width:100%; min-width:0;
  scroll-padding-inline:.4rem; overscroll-behavior-x:contain; scrollbar-width:thin;}
.monthStrip button {flex:1 0 auto; min-width:5.6rem; padding:.43rem .74rem; color:var(--muted);
  border-radius:14px; background:var(--soft); border:1px solid transparent; line-height:1.3;}
.monthStrip button[aria-pressed=true] {background:var(--accent); color:var(--bg);}
.monthStrip small {display:block; margin-top:.18rem; font-size:.8rem; font-weight:500;}
.monthStrip button:focus-visible {outline-offset:-3px;}
#months {display:grid; gap:.6rem; padding:.3rem 0; grid-template-columns:repeat(auto-fit,minmax(min(8.4rem,100%),1fr));}
#months button {text-align:left; border:1px solid var(--line); padding:.65rem .75rem; display:grid; color:var(--ink); font-size:.92rem;}
#months button[aria-pressed=true] {border-color:var(--accent); background:var(--soft);}
#months span {font-size:.88rem; margin:.25rem 0; font-weight:500;}
#months small {font-size:.82rem; color:var(--accent); font-weight:500;}
#months i {display:block; height:4px; margin:.15rem 0 .4rem; border-radius:4px; background:var(--line); overflow:hidden;}
#months i::after {content:""; display:block; height:100%; width:var(--ratio); background:var(--accent);}
#employment {margin-top:.8rem; padding:.7rem 1rem; background:var(--surface); border-radius:18px;}
#employment button {padding-inline:0;}
#employment label {font-size:.9rem;}
#employmentState {color:var(--ink); font-weight:600;}
#employment>div {flex:1 1 10rem;}
#departure {margin-top:.4rem;}
#periodHint {margin-top:.55rem; color:var(--warn);}
#returned {margin-bottom:.8rem;}
#filters {display:flex; flex-wrap:wrap; gap:.5rem; margin-top:.35rem;}
#filters button {padding:.4rem .85rem; font-size:.88rem; border-radius:24px; color:var(--muted); background:var(--surface);}
#filters #splitToggle {color:var(--accent); background:var(--soft);}
#filters #splitToggle[aria-expanded=true], #filters [aria-pressed=true] {color:var(--accent); background:var(--soft); outline:1px solid var(--accent);}
#splitPlan {margin:.55rem 0; padding:.65rem .9rem 1rem; background:var(--surface); border-radius:18px;}
#splitPlan h2 {font-size:1.02rem;}
#splitChoices {max-height:16rem; max-height:min(32dvh,20rem); overflow-y:auto; margin:.45rem 0; overscroll-behavior:contain;}
#splitChoices label {min-height:52px; display:flex; align-items:center; gap:.7rem; padding:.5rem 0; border-bottom:1px solid var(--line); cursor:pointer;}
#splitChoices input {margin:0;}
#splitChoices label>span {flex:1; font-size:.93rem;}
#splitChoices small {display:block; color:var(--muted); font-size:.79rem;}
#splitChoices b {font-variant-numeric:tabular-nums; font-weight:600; color:var(--accent); white-space:nowrap;}
#splitPlan .primary {font-size:.96rem; margin-top:.4rem; min-height:46px;}
#suggestions button {display:flex; gap:.8rem; align-items:center; justify-content:space-between;
  width:100%; margin-top:.5rem; background:var(--soft); text-align:left;}
#suggestions span:first-child {flex:1; font-size:.94rem; color:var(--ink);}
#projectActions {display:flex; flex-wrap:wrap; align-items:center; gap:.5rem; margin-top:1rem;}
#projectActions h2 {flex:1 1 6rem;}
#addProject {background:var(--soft); color:var(--accent);}
#filter {margin-top:.7rem;}
#picker {margin-top:.8rem;}
#picker h2 {margin-bottom:.2rem;}
#picker .row button {padding-inline:0;}
#catalogSearch {margin-top:.8rem;}
#resultsCount {margin-top:.9rem;}
#results button {width:100%; display:flex; gap:.65rem; align-items:center; text-align:left;
  border-radius:0; border-bottom:1px solid var(--line); padding:.9rem 0;}
#results button>span:first-child {flex:1 1 auto; color:var(--ink);}
#results .sub,#results b {display:block;}
#results .sub {font-weight:400;}
#results button:disabled {opacity:1;}
#results button:disabled span {color:var(--muted);}
#custom label {font-weight:600; display:block; margin:.9rem 0;}
#custom input {font-weight:400; margin-top:.3rem;}
input[type=date] {text-align:left; appearance:none;}
input[type=date]::-webkit-date-and-time-value {text-align:left;}
#employmentReview {margin:.7rem 0;}
#picker input {scroll-margin-block:6rem;}
#hint,#nothing,#legacy {margin-top:.6rem; font-size:.85rem;}
.entry {scroll-margin-block:1rem 3rem; display:flex; align-items:center; gap:.44rem; border-bottom:1px solid var(--line); padding:.45rem 0; flex-wrap:wrap;}
.entry .project {display:flex; align-items:center; gap:.65rem; padding:.35rem 0; flex:1 1 9rem; min-height:58px; text-align:left; color:var(--ink);}
.project .title {display:block; font-weight:580; font-size:1rem;}
.project .copy {flex:1;}
.project .sub {display:block; font-weight:400; font-size:.81rem; margin-top:.1rem;}
.project .badge {width:2.5rem; height:2.5rem; border-radius:14px; display:grid; place-items:center; flex-shrink:0; background:var(--soft); color:var(--blue);}
.entry:nth-child(3n+2) .badge {background:var(--sea); color:var(--jade);}
.entry:nth-child(3n) .badge {background:var(--lilac); color:var(--violet);}
.project .value {color:var(--muted); font-size:.9rem; text-align:right; font-weight:450;}
.project .value b {color:var(--ink); font-size:1.45rem; line-height:1.2;}
.project .value.invalid b {color:var(--error);}
.entry .fill,#fillAmount {font-size:.89rem; background:var(--soft); padding:.45rem .7rem; border-radius:24px; margin-left:auto;}
#entries .warn,#details .warn {color:var(--warn);}
#totals {font-size:.89rem; font-weight:550; color:var(--muted); flex:1 1 11rem;}
.dock .row {min-height:44px; padding-bottom:.2rem;}
#next {padding-inline:0; font-size:.93rem;}
#totals.problem,#months .problem {color:var(--warn);}
.dock {position:sticky; bottom:0; z-index:2; background:var(--bg); border-top:1px solid var(--line); margin-top:.85rem; padding:.25rem 0 max(.7rem,env(safe-area-inset-bottom));}
#edit {display:flex; flex-direction:column; min-height:calc(100vh - 10rem); min-height:calc(100dvh - 10rem);}
#edit .space {min-height:1rem; flex:1;}
#undo {background:var(--soft); border-radius:28px; min-height:52px;}
.buttons {display:flex; gap:.65rem;}
.buttons .primary {flex:1;}
.buttons #undo {flex:0 1 auto;}
#details p {margin-top:.5rem;}
#details .row {align-items:baseline; margin-top:.75rem; padding-top:.65rem; border-top:1px solid var(--line); font-size:.93rem;}
#details .row span {flex:1 1 10rem;}
#details .row b {color:var(--positive);}
#agreement {display:flex; gap:.55rem; align-items:center;}
#reviewPane .actions {display:grid; grid-template-columns:1fr 2fr; gap:.6rem; margin-top:.8rem;}
#done {text-align:center; padding:1.35rem .75rem; background:var(--sky);}
#done h2 {color:var(--positive); font-size:1.55rem;}
#done h2::before {content:"✓"; display:block; height:3.7rem; width:3.7rem; line-height:3.7rem;
  margin:0 auto .7rem; color:var(--positive); background:var(--bg); border-radius:50%;}
#details .summary {border:0; margin:0; padding:0; align-items:center;}
#details .summary h2 {flex:1 1 10rem; font-size:1.05rem;}
#details .summary button {padding-inline:0; font-size:.9rem;}
#done p {margin:.5rem 0;}
#daySheet {position:fixed; inset:auto 0 0; max-height:94vh; max-height:94dvh; width:100%; max-width:36rem; margin:auto auto 0;
  border:0; border-radius:28px 28px 0 0; padding:.6rem 5% max(1rem,env(safe-area-inset-bottom)); color:var(--ink); background:var(--island); overflow:auto; overscroll-behavior:contain;}
#daySheet:not([open]) {display:none;}
#daySheet::backdrop {background:#0d163956; -webkit-backdrop-filter:blur(5px); backdrop-filter:blur(5px);}
#daySheet.fallback {display:block; z-index:20; box-shadow:0 -70vh 0 70vh #0d16397a;}
body.sheetOpen main[aria-hidden="true"] {pointer-events:none;}
#daySheet::before {content:""; width:38px; height:5px; border-radius:12px; display:block; margin:0 auto .45rem; background:var(--edge); opacity:.5;}
#daySheet h2 {flex:1;}
#daySheet #amount {font-size:2.25rem; line-height:1.2; color:var(--ink); font-weight:630; letter-spacing:-.03em; padding:.3rem .4rem; background:var(--surface); border:0; border-radius:12px; width:6ch; max-width:calc(100% - 2rem); margin:.25rem 0 .25rem .25rem; min-width:0;}
#daySheet #amount:focus-visible {outline-width:2px; outline-offset:1px;}
#valueLine {margin:.7rem 0;}
#valueLine label {display:flex; align-items:center; flex:1 1 8rem; gap:.7rem;}
#valueLine label span {flex-shrink:0;}
#balance {color:var(--accent); font-size:.93rem;}
#balance.warn {color:var(--warn);}
#digits {display:grid; grid-template-columns:repeat(3,1fr); gap:7px; margin:1rem 0;}
#digits button {padding:.45rem 0; font-size:1.38rem; min-height:50px; font-weight:550; color:var(--ink); background:var(--surface);}
#digits button:nth-child(10),#digits button:last-child {background:transparent;}
#sheetActions {position:sticky; bottom:0; background:var(--island); padding-block:.4rem; display:grid; grid-template-columns:2fr 3fr; gap:.7rem;}
#daySheet {scroll-padding-bottom:6rem;}
#digits button {scroll-margin-top:1rem;}
#sheetActions .secondary {margin:0;}
#finishDay:only-child,#nextDay[hidden]+#finishDay {grid-column:1 / -1;}
#removeProject {color:var(--error); margin-inline:auto; display:block;}
body.sheetOpen {overflow:hidden;}
body.typing #digits {display:none;}
body.typing #daySheet {bottom:var(--keyboardInset,0px); max-height:var(--availableHeight,48vh);}
@media(prefers-reduced-motion:no-preference){
  #daySheet[open] {animation:appear .19s ease-out;}
  @keyframes appear {from{transform:translateY(25%);opacity:.5} to{transform:translateY(0);opacity:1}}
}
@media(max-height:630px) {
  #digits {margin:.45rem 0; gap:5px;}
  #digits button {min-height:44px; padding:.25rem 0;}
  #valueLine {margin:.25rem 0;}
}
@media(max-height:540px),(max-width:20rem) { .dock {position:static;} }
@media(max-width:22rem) {
  #hero {padding-inline:4%;}
  #heroCopy p {font-size:.75rem;}
  .entry .project {gap:.42rem;}
  .project .badge {width:2rem; height:2rem; border-radius:10px;}
  #digits button {font-size:1.15rem;}
  #daySheet #amount {font-size:1.65rem;}
}
body.typing .dock {position:static;}
@media(min-width:500px){ main,#daySheet {padding-inline:24px;} }
@media(min-width:700px){ #daySheet {margin:auto; border-radius:28px;} }
</style>
</head>
<body>
<main>
<header class="row">
 <div class="brand"><img decoding="async" loading="lazy" src="${cover}" width="31" height="31" alt="">部门工作台</div>
 <button id="exit" hidden>切换人员</button>
</header>
<section id="opening" role="status">
 <h1>工时填报</h1>
 <p id="openingMessage">正在打开填报表…</p>
 <button id="retryOpening" type="button" class="secondary" hidden>重新加载</button>
 <noscript>请启用 JavaScript，或在系统浏览器中打开群内完整链接。</noscript>
</section>
<script id="openingGuard" nonce="${nonce}">
(function () {
  var opening = document.getElementById("opening");
  var retry = document.getElementById("retryOpening");
  retry.onclick = function () { location.reload(); };
  window.setTimeout(function () {
    if (opening.hidden) return;
    document.getElementById("openingMessage").textContent =
      "填报页未加载完成。请检查网络后重试，或点微信右上角「…」在浏览器中打开。已提交请用原浏览器查看。";
    retry.hidden = false;
  }, 8000);
})();
</script>
<section id="login" hidden>
 <div class="intro"><h1>工时填报</h1>
  <p>核对本人信息后，按项目填写出勤天数。</p>
  ${horizon()}
 </div>
 <form id="identity" method="post" autocomplete="off">
  <label>姓名<input id="name" required maxlength="80" placeholder="请输入姓名" enterkeyhint="next"></label>
  <label>员工编号<input id="employee" required maxlength="80" autocapitalize="off" spellcheck="false" placeholder="请输入完整工号，保留开头的 0" enterkeyhint="go"></label>
  <button class="primary" id="open" disabled>查看我的项目</button>
 </form>
</section>
<div id="status" class="alert" role="alert" tabindex="-1" hidden></div>
<section id="restore" hidden>
 <h1>从群消息恢复邀请</h1>
 <p>请向发起人索要「分享群链接」的文字消息，复制整条消息或完整网址，粘贴到下方。</p>
 <textarea id="inviteText" aria-label="本次填报的完整链接" rows="3" maxlength="2048" autocomplete="off" autocapitalize="off" autocorrect="off" spellcheck="false" placeholder="粘贴完整链接或分享消息"></textarea>
 <button id="restoreLink" class="primary" type="button">打开本次填报</button>
 <p>仅在本机核对链接，不上传粘贴内容。请勿向群外转发。</p>
</section>
<button id="reload" class="secondary" hidden>重新核对提交状态</button>
<p id="privacy" hidden><strong>仅供部门内部使用。</strong>请用个人设备，勿转发链接。本机草稿加密保存，7 天内且截止前可恢复。提交后用原浏览器修改，换机请联系负责人退回。</p>
<section id="task" hidden>
 <div class="row"><h1 id="who"></h1><button id="employmentJump" hidden>离职时间</button></div>
 <p id="meta"></p>
 <p class="alert" id="returned" hidden>原记录已退回，暂不计入汇总。请核对全部月份后重新提交。</p>
 <section id="edit" hidden>
  <div id="draftBox" class="sub" hidden><span id="draftStatus" role="status"></span><button id="discardDraft">放弃草稿</button></div>
  <div id="hero">
   <div id="heroCopy">
    <button id="openMonths" aria-controls="months" aria-expanded="false"><span id="monthLabel"></span>
     <svg width="16" height="16" viewBox="0 0 24 24" aria-hidden="true" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="2.4" fill="none"><path d="M5 9l7 7 7-7"/></svg>
    </button>
    <div id="remaining"></div>
    <p id="deadline"></p>
   </div>
   <div id="dial" aria-hidden="true">
    <svg viewBox="0 0 130 130">
     <defs><linearGradient id="ringColor" x1="0" y1="0" x2="1" y2="1"><stop stop-color="#957aff"/><stop offset=".53" stop-color="#5363f6"/><stop offset="1" stop-color="#39a3ff"/></linearGradient></defs>
     <circle id="dialTrack" cx="65" cy="65" r="58" stroke-width="10" fill="none"/>
     <circle id="dialArc" cx="65" cy="65" r="58" stroke="url(#ringColor)" stroke-width="10" fill="none" stroke-dasharray="0 365"/>
     <circle id="dialTicks" cx="65" cy="65" r="58" stroke-width="10" fill="none" stroke-dasharray="2 14"/>
    </svg>
    <div id="dialLabels"><b id="dialTotal"></b><span id="dialTarget"></span></div>
   </div>
   ${horizon(true)}
  </div>
  <div id="monthStrip" class="monthStrip" role="group" aria-label="切换填报月份" hidden></div>
  <div id="months" role="group" aria-label="选择填报月份" hidden></div>
  <div id="projectActions">
   <h2 id="editorTitle" tabindex="-1">我的项目</h2>
   <button class="circle" id="searchToggle" aria-expanded="false" aria-controls="filter" aria-label="搜索我的项目" hidden>
    <svg width="21" height="21" viewBox="0 0 24 24" aria-hidden="true" stroke="currentColor" stroke-linecap="round" stroke-width="2" fill="none"><circle cx="10" cy="10" r="7"/><path d="M15 15l6 6"/></svg>
   </button>
   <button id="addProject" class="circle" aria-label="添加项目" hidden>
    <svg width="23" height="23" viewBox="0 0 24 24" aria-hidden="true" stroke="currentColor" stroke-linecap="round" stroke-width="2" fill="none"><path d="M5 12h14M12 5v14"/></svg>
   </button>
  </div>
  <input type="search" id="filter" hidden aria-label="筛选我的项目" placeholder="名称、编号或拼音首字母" autocomplete="off">
  <div id="filters" hidden>
   <button id="recentOnly" aria-pressed="false">常用项目</button>
   <button id="enteredOnly" aria-pressed="false">只看已填</button>
   <button id="splitToggle" hidden aria-expanded="false" aria-controls="splitPlan">均分剩余</button>
  </div>
  <section id="splitPlan" aria-labelledby="splitTitle" hidden>
   <div class="row"><h2 id="splitTitle" tabindex="-1">均分剩余天数</h2><button id="splitCancel">取消</button></div>
   <p>仅列出当前筛选中本月有效的空白项目，已填写的数值和 0 天均保留。</p>
   <div id="splitChoices"></div>
   <button id="splitApply" class="primary" aria-live="polite"></button>
  </section>
  <div id="suggestions" hidden></div>
  <p id="legacy" hidden>如需新增项目或填写离职时间，请发起人在原任务点「启用新项目与离职填报」，然后重新打开原链接。</p>
  <div id="entries"></div>
  <p id="nothing" hidden>没有匹配的项目，试试其他关键词。</p>
  <p id="hint">项目可填 0 天。填满当月天数后，其余空白项自动计 0。</p>
  <div class="row" id="employment" hidden>
   <div>
    <span class="sub">入职时间　<span id="joined"></span></span><br>
    <label for="departure">离职时间　</label><span class="sub" id="employmentState"></span>
   </div>
   <button id="changeDeparture" aria-controls="departure">填写</button>
   <input type="date" id="departure" hidden autocomplete="off" max="2099-12-31">
  </div>
  <p id="periodHint" role="status" hidden></p>
  <div class="space"></div>
  <div class="dock">
   <div class="row"><div id="totals" aria-live="polite"></div><button id="next" hidden>下一月 ›</button></div>
   <button id="locate" hidden>定位有误的项目</button>
   <div class="buttons"><button id="undo" hidden>撤销</button><button id="review" class="primary">核对全部月份</button></div>
  </div>
 </section>
 <section id="picker" hidden>
  <div class="row"><h2 id="pickerTitle" tabindex="-1">添加项目</h2><button id="cancelPicker">返回填报</button></div>
  <section id="listPane">
   <input id="catalogSearch" type="search" autocomplete="off" autocapitalize="off" spellcheck="false" aria-label="搜索项目清单" placeholder="编号、名称或拼音首字母">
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
  <div id="reviewMonths" class="monthStrip" role="group" aria-label="按月查看明细" hidden></div>
  <div id="details"></div>
  <div id="check">
   <label id="agreement" class="alert" hidden><input type="checkbox" id="confirm"><span id="reason"></span></label>
   <p id="lock">提交后计入部门汇总。截止前可用此浏览器修改。</p>
   <div class="actions"><button id="back">返回修改</button><button id="send" class="primary">确认提交</button></div>
  </div>
 </section>
</section>
</main>
<dialog id="daySheet" aria-labelledby="dayTitle" aria-modal="true">
 <div class="row"><h2 id="dayTitle"></h2><button class="circle" id="cancelDay" aria-label="取消编辑">✕</button></div>
 <div class="sub" id="dayInfo"></div>
 <div class="row" id="valueLine">
  <label><input id="amount" aria-label="出勤天数" aria-describedby="balance" autocomplete="off" maxlength="16" inputmode="none" enterkeyhint="done"><span>天</span></label>
  <button id="fillAmount"></button>
 </div>
 <p id="balance" role="status"></p>
 <div id="digits" role="group" aria-label="填写天数"></div>
 <div id="sheetActions"><button id="nextDay" class="secondary">下一项</button><button id="finishDay" class="primary">完成</button></div>
 <button id="removeProject" hidden>移除新增项目</button>
</dialog>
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
  // Preserve the entire invitation in the fragment. Only known forwarding
  // markers may follow the exact value. Never recover it from query parameters.
  function invitationPart(hash) {
    const match = /^#([a-f0-9]{64})(?:[?&](?:from=(?:groupmessage|singlemessage|timeline)(?:&isappinstalled=[01])?|isappinstalled=[01]))?(?:#wechat_redirect)?$/.exec(hash);
    return match ? match[1] : "";
  }

  function fromMessage(text) {
    const links = text.trim().split(/\r?\n/).map(line => line.trim()).filter(line => /^https:\/\//i.test(line));
    if (links.length !== 1) return "";
    try {
      const link = new URL(links[0]);
      if (link.origin !== location.origin || link.username || link.password ||
          link.pathname.replace(/\/$/, "") !== "/hours/" + id) return "";
      return invitationPart(link.hash);
    } catch { return ""; }
  }

  let secret = invitationPart(location.hash);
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
  let editIndex = -1, lastEdit = null;
  let dayHistory = false, leavingDay = false;
  const canonical = code => code.trim().normalize("NFKC").toUpperCase();
  const period = p => p.start && p.end ? p.start + " 至 " + p.end :
    p.start ? p.start + " 起 · 进行中" : p.end ? "截至 " + p.end : "";
  const outside = (key, start, end) => (start && key < start.slice(0,7)) || (end && key > end.slice(0,7));
  const originalDeparture = () => info && info.departure || "";
  const departure = () => originalDeparture() || $("departure").value;
  const absent = key => info && outside(key, info.joined, departure());
  // Generate optional initials in memory only. Browsers without a Chinese
  // sort order retain exact name/code search. Do not upload project names.
  const initials = (() => {
    try {
      const cmp = new Intl.Collator("zh-Hans-CN-u-co-pinyin").compare;
      const letters = "ABCDEFGHJKLMNOPQRSTWXYZ", starts = Array.from("阿八擦搭蛾发噶哈击喀拉妈拿哦啪期然撒塌挖西压匝");
      if (!starts.every((c,i) => !i || cmp(starts[i-1],c) < 0)) return () => "";
      const cache = new WeakMap();
      const chars = new Map();
      return project => {
        if (cache.has(project)) return cache.get(project);
        let text = "";
        for (const c of canonical(project.title)) {
          if (/[A-Z0-9]/.test(c)) { text += c; continue; }
          if (c < "一" || c > "龥") continue;
          if (!chars.has(c)) {
            let lo = 0, hi = starts.length;
            while (lo < hi) {
              const mid = (lo + hi) >> 1;
              if (cmp(c,starts[mid]) >= 0) lo = mid + 1;
              else hi = mid;
            }
            chars.set(c,letters[Math.max(0,lo - 1)]);
          }
          text += chars.get(c);
        }
        cache.set(project,text);
        return text;
      };
    } catch { return () => ""; }
  })();
  const matchesProject = (p,q) => !q || canonical(projectLabel(p)).includes(q) ||
    (/^[A-Z]{2,}$/.test(q) && initials(p).includes(q));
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
        months:record.months.map(m => m.key), month, inputs, focus:lastEdit?.month === month ? lastEdit.index : null,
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
    if (editIndex !== -1) closeDay();
    resetUndo();
    auth = record = projects = inputs = personKey = info = catalog = catalogCodes = null;
    cache = null;
    recentCodes.clear();
    suggested = [];
    previousLabel = "";
    draftNotice();
    submissionState = "ready";
    closeSplit();
    $("splitTitle").textContent = "";
    $("departure").value = "";
    $("catalogSearch").value = "";
    $("custom").reset();
    $("amount").value = "";
    $("picker").hidden = true;
    for (const id of ["joined","employmentState","employmentReview","periodHint","results","resultsCount","customWarning",
      "monthLabel","deadline","dialTotal","dialTarget","remaining","dayInfo","dayTitle","balance","fillAmount"]) $(id).replaceChildren();
    dirty = false;
    $("identity").reset();
    setSearch(false);
    $("dialArc").setAttribute("stroke-dasharray","0 365");
    $("beacon").setAttribute("transform","translate(20 42)");
    $("who").textContent = $("meta").textContent = $("receipt").textContent = $("reason").textContent = $("totals").textContent = "";
    for (const id of ["months","monthStrip","reviewMonths","entries","details","suggestions","recentOnly","enteredOnly"]) $(id).replaceChildren();
    $("exit").hidden = $("task").hidden = true;
    $("login").hidden = $("privacy").hidden = false;
    alertUser();
    window.scrollTo(0,0);
  }

  function populate(data, decoded, draft) {
    resetUndo();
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
    else {
      showEditor();
      if (draft && Number.isInteger(draft.focus) && draft.focus >= 0 && draft.focus < projects.length)
        focusEntry(draft.focus);
    }
  }

  async function openForm(event) {
    event.preventDefault();
    if (!secret || pending || $("open").disabled || auth) return;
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
    const end = stamp(record.deadline);
    $("deadline").textContent = Number(end.slice(5,7)) + " 月 " + Number(end.slice(8,10)) + " 日 " + end.slice(11) + " 截止";
    $("openMonths").setAttribute("aria-describedby", "meta");
    $("searchToggle").hidden = projects.length < 3;
    setSearch(!$("searchToggle").hidden && !!$("filter").value);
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
    resetUndo();
    const date = $("departure");
    changed();
    const invalid = !date.hidden && (!date.value || !date.validity.valid);
    date.setAttribute("aria-invalid", String(invalid));
    alertUser();
    calculate();
    filterProjects();
  }

  function showPicker() {
    if (!info || pending) return;
    if (projects.length - originalCount >= 20) return alertUser("每人最多添加 20 个项目。如需更多，请联系负责人。");
    alertUser();
    $("edit").hidden = true;
    $("meta").hidden = true;
    $("employmentJump").hidden = true;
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
    const matches = catalog.filter(p => matchesProject(p,q));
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
    // Keep the added row visible and editable, even when the project falls outside this month.
    openDay(projects.length - 1);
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

  function setSearch(open) {
    $("filter").hidden = !open;
    $("searchToggle").setAttribute("aria-expanded",String(open));
    if (!open) $("filter").value = "";
  }

  function resetUndo() {
    lastEdit = null;
    $("undo").hidden = true;
    $("undo").removeAttribute("aria-label");
  }

  // Empty rows are represented as zero when the month fills up. Derive the
  // presentation so undo, editing and switching months never erase typed days.
  function updateEntry(index, value) {
    const n = units(value), rest = restFor(index);
    if (!Number.isFinite(n) || (n > 0 && absent(record.months[month].key)) ||
        (n > rest && n > 0 && n >= units(inputs[index][month]))) return;
    const before = inputs[index][month];
    if (before === value) return;
    lastEdit = {index, month, before};
    $("undo").hidden = false;
    $("undo").setAttribute("aria-label","撤销 " + projectLabel(projects[index]) + " 的天数修改");
    inputs[index][month] = value;
    alertUser();
    changed();
    calculate();
    filterProjects();
  }

  function undoEntry() {
    if (!lastEdit || lastEdit.month !== month || editIndex !== -1 || pending) return;
    const {index,before,batch} = lastEdit;
    resetUndo();
    if (batch) {
      for (const entry of batch) inputs[entry.index][month] = entry.before;
    } else inputs[index][month] = before;
    changed();
    calculate();
    filterProjects();
    focusEntry(index);
  }

  function splitCandidates() {
    const key = record.months[month].key;
    const remaining = target(month) - total(month);
    const date = $("departure");
    if (absent(key) || !(remaining > 0) || (!date.hidden && (!date.value || !date.validity.valid))) return [];
    const indices = [];
    for (const [i,p] of projects.entries()) {
      if (!$("entries").children[i].hidden && !inputs[i][month].trim() && !outside(key,p.start,p.end))
        indices.push(i);
    }
    return indices;
  }

  function closeSplit() {
    if (!$("splitPlan").hidden) $("review").textContent = "核对全部月份";
    $("splitPlan").hidden = true;
    $("splitToggle").setAttribute("aria-expanded","false");
    $("splitChoices").replaceChildren();
    $("splitApply").textContent = "";
  }

  // Integer hundredths, including the remainder, stay exact for every project count.
  function splitPreview() {
    const eligible = new Set(splitCandidates());
    const choices = [...$("splitChoices").children];
    const selected = choices.filter(row => eligible.has(row.index) && row.querySelector("input").checked);
    const remaining = target(month) - total(month);
    const count = selected.length;
    const portions = [];
    for (const row of choices) row.querySelector("b").textContent = "—";
    const valid = count >= 2 && remaining >= count;
    if (valid) {
      const base = Math.floor(remaining/count);
      selected.forEach((row,i) => {
        const value = days(base + (i < remaining % count ? 1 : 0));
        row.querySelector("b").textContent = value + " 天";
        portions.push({index:row.index,value,before:inputs[row.index][month]});
      });
    }
    $("splitApply").disabled = !valid;
    $("splitApply").textContent = count < 2 ? "请至少选 2 项" : !valid ? "每项至少 0.01 天，请减少勾选" :
      "将 " + days(remaining) + " 天分给 " + count + " 个项目";
    return portions;
  }

  function openSplit() {
    if (pending || editIndex !== -1 || !$("splitPlan").hidden) return closeSplit();
    const candidates = splitCandidates();
    if (candidates.length < 2) return;
    $("splitChoices").replaceChildren();
    for (const index of candidates) {
      const row = node("label"), check = node("input"), p = projects[index];
      row.index = index;
      check.type = "checkbox";
      check.checked = true;
      check.onchange = splitPreview;
      const caption = node("span",p.title);
      caption.append(node("small",p.code));
      row.append(check,caption,node("b"));
      $("splitChoices").append(row);
    }
    $("splitTitle").textContent = shortMonth(record.months[month]) + " · 均分剩余天数";
    $("splitPlan").hidden = false;
    $("review").textContent = "请先确认或取消均分";
    $("splitToggle").setAttribute("aria-expanded","true");
    splitPreview();
    $("splitTitle").focus({preventScroll:true});
    $("splitPlan").scrollIntoView({block:"nearest"});
  }

  function applySplit() {
    if (pending || editIndex !== -1 || $("splitPlan").hidden || $("edit").hidden) return;
    const batch = splitPreview();
    if (!batch.length) return;
    for (const item of batch) inputs[item.index][month] = item.value;
    lastEdit = {month,index:batch[0].index,batch};
    $("undo").hidden = false;
    $("undo").setAttribute("aria-label","撤销本月 " + batch.length + " 个项目的均分");
    alertUser();
    changed();
    calculate();
    filterProjects();
    focusEntry(lastEdit.index);
  }

  function focusEntry(i) {
    const row = $("entries").children[i];
    const project = row && !row.hidden ? row.querySelector(".project") : $("editorTitle");
    project.focus({preventScroll:true});
    project.scrollIntoView({block:"nearest"});
  }

  function removeProject(i) {
    if (i < originalCount || ((inputs[i].some(v => v.trim()) || $("amount").value.trim()) &&
        !window.confirm("移除项目将清除它在全部月份的天数，确定移除吗？"))) return;
    closeDay();
    projects.splice(i,1);
    inputs.splice(i,1);
    changed();
    alertUser();
    updateMeta();
    selectMonth(month);
    focusEntry(Math.min(i,projects.length-1));
  }

  // The bottom sheet commits one valid amount at a time. Keep integer hundredths
  // through the preview, quick-fill and undo paths, including over-allocation.
  function restFor(i) {
    let result = target(month);
    inputs.forEach((row,j) => { if (i !== j) result -= units(row[month]); });
    return result;
  }

  function nextVisible(i) {
    for (let j=i+1;j<projects.length;j++) if (!$("entries").children[j].hidden) return j;
    return -1;
  }

  function previewAmount() {
    if (editIndex < 0) return;
    const value = units($("amount").value), rest = restFor(editIndex);
    const off = absent(record.months[month].key);
    const invalid = !Number.isFinite(value);
    const diff = rest - value;
    const tooMany = diff < 0;
    const message = invalid ? "请输入 0 至 31 天，最多两位小数" :
      off && value > 0 ? "本月不在任职期间，请留空或填 0 天" :
      tooMany ? "本月上限 " + days(target(month)) + " 天，" +
        (rest < 0 ? "请先调减其他项目" : "此项最多填 " + days(rest) + " 天") :
      !Number.isFinite(rest) ? "其他项目的天数需要核对" :
      off ? "不在任职期" : diff === 0 ? "本月已填完" :
      (diff > 0 ? "本月还差 " : "本月多填 ") + days(Math.abs(diff)) + " 天";
    $("amount").setAttribute("aria-invalid",String(invalid || !!(off && value > 0) || tooMany));
    $("balance").textContent = message;
    $("balance").classList.toggle("warn",invalid || !!(off && value > 0) || !Number.isFinite(rest) || diff < 0);
    $("fillAmount").hidden = !!off || !Number.isFinite(rest) || rest < 0 || rest === value;
    $("fillAmount").textContent = $("fillAmount").hidden ? "" :
      (value > rest ? "减至 " : value > 0 ? "填至 " : "填余 ") + days(rest) + " 天";
    // When correcting an existing invalid draft, allow clearing one row at a
    // time even if the other rows alone still exceed the monthly maximum.
    $("finishDay").disabled = $("nextDay").disabled = invalid || !!(off && value > 0) ||
      (tooMany && value > 0 && value >= units(inputs[editIndex][month]));
  }

  // Some Android hosts deliver Back as page navigation rather than a
  // dialog cancel. Keep a single transient entry across "next project".
  // No link, worker credentials or draft data are copied into its state.
  function trackDay() {
    if (leavingDay || !/Android/i.test(window.navigator?.userAgent || "")) return;
    try {
      window.history.pushState({hoursSheet:true},"");
      dayHistory = true;
    } catch { /* Embedded browsers may disable pushState. */ }
  }
  window.addEventListener("popstate", () => {
    if (leavingDay) {
      leavingDay = false;
      if (editIndex >= 0) trackDay();
    } else if (dayHistory && editIndex >= 0) {
      dayHistory = false;
      closeDay();
    }
  });

  function openDay(index) {
    if (pending || $("edit").hidden || index < 0 || !projects[index]) return;
    const dialog = $("daySheet"), p = projects[index];
    editIndex = index;
    $("dayTitle").textContent = p.title;
    $("dayInfo").textContent = label(record.months[month]) + " · " + p.code +
      (period(p) ? " · " + period(p) : "") + (outside(record.months[month].key,p.start,p.end) ? " · 本月在项目期外" : "");
    $("amount").value = inputs[index][month];
    $("amount").placeholder = "0";
    $("nextDay").hidden = nextVisible(index) < 0;
    $("removeProject").hidden = index < originalCount;
    previewAmount();
    if (!dialog.hasAttribute("open")) {
      document.body.classList.add("sheetOpen");
      try { if (typeof dialog.showModal === "function") dialog.showModal(); } catch {}
      if (!dialog.hasAttribute("open")) {
        dialog.setAttribute("open","");
        dialog.classList.add("fallback");
        const main = document.querySelector("main");
        main.setAttribute("aria-hidden","true");
        main.inert = true;
      }
      trackDay();
    }
    dialog.scrollTop = 0;
    $("amount").focus({preventScroll:true});
    $("amount").select();
  }

  function closeDay() {
    const dialog = $("daySheet"), index = editIndex;
    editIndex = -1;
    if (dialog.open && typeof dialog.close === "function") dialog.close();
    dialog.removeAttribute("open");
    if (dialog.classList.contains("fallback")) {
      dialog.classList.remove("fallback");
      const main = document.querySelector("main");
      main.removeAttribute("aria-hidden");
      main.inert = false;
    }
    document.body.classList.remove("sheetOpen");
    $("amount").value = "";
    if (dayHistory) {
      dayHistory = false;
      try {
        if (window.history.state?.hoursSheet && window.history.length > 1) {
          leavingDay = true;
          window.history.back();
        }
      } catch { leavingDay = false; }
    }
    if (index >= 0) focusEntry(index);
  }

  function finishAmount(next) {
    if (editIndex < 0) return;
    previewAmount();
    if ($("finishDay").disabled) return;
    const i = editIndex;
    const n = next ? nextVisible(i) : -1;
    const raw = $("amount").value.trim();
    updateEntry(i,raw ? days(units(raw)) : "");
    if (n >= 0) openDay(n);
    else closeDay();
  }

  function typeDigit(key) {
    const field = $("amount");
    let a = field.selectionStart, b = field.selectionEnd;
    if (key === "erase" && a === b) a = Math.max(0,a-1);
    const part = key === "erase" ? "" : key === "." && a === 0 ? "0." : key;
    if (field.value.length - (b-a) + part.length > field.maxLength) return;
    field.setRangeText(part,a,b,"end");
    previewAmount();
  }

  function calculate() {
    const sums = record.months.map((_,j) => total(j));
    const sum = sums[month], delta = target(month) - sum;
    const invalid = sums.findIndex((n,j) => !Number.isFinite(n) || n > target(j));
    const off = absent(record.months[month].key);
    const invalidDate = !$("departure").hidden && (!$("departure").value || !$("departure").validity.valid);
    $("periodHint").hidden = !(off || invalidDate);
    $("periodHint").textContent = invalidDate ? "请填写不早于入职时间的离职日期，仍在职请点「改为在职」。" :
      "本月不在任职期间，出勤请留空或填 0 天。";
    sums.forEach((value,j) => {
      const tab = $("months").children[j];
      const gap = target(j) - value, invalidValue = !Number.isFinite(value) || gap < 0;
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
      const shortcut = $("monthStrip").children[j];
      shortcut.setAttribute("aria-pressed",String(month === j));
      shortcut.querySelector("small").textContent = invalidValue || outsidePeriod ? detail.textContent :
        days(value) + " / " + record.months[j].days + " 天";
    });
    const valueValid = Number.isFinite(sum);
    $("dialTotal").textContent = valueValid ? days(sum) : "—";
    $("dialTarget").textContent = "/ " + record.months[month].days + " 天";
    $("remaining").classList.toggle("problem", !valueValid || delta < 0 || !!(off && sum > 0));
    if (valueValid && !off && delta && sum <= 3100) {
      $("remaining").replaceChildren(delta > 0 ? "还差 " : "多填 ",node("b",days(Math.abs(delta)))," 天");
    } else $("remaining").textContent = $("months").children[month].querySelector("small").textContent;
    const ratio = !valueValid ? 0 : target(month) ? Math.min(1,sum/target(month)) : 1;
    const circumference = 2*Math.PI*58;
    $("dialArc").setAttribute("stroke-dasharray",(ratio*circumference)+" "+(circumference+1));
    $("dialTicks").setAttribute("stroke-dasharray","2 "+(circumference/Math.max(1,record.months[month].days)-2));
    const t = .06 + .88 * ratio;
    $("beacon").setAttribute("transform","translate("+360*t+" "+(49-140*t*(1-t))+")");
    for (let i = 0; i < projects.length; i++) {
      const item = $("entries").children[i];
      const value = units(inputs[i][month]);
      const remaining = target(month) - sum + value;
      const action = item.querySelector(".fill");
      const project = item.querySelector(".project"), detail = item.querySelector(".value");
      const problem = !Number.isFinite(value) || !!(off && value > 0);
      project.setAttribute("aria-invalid",String(problem));
      action.hidden = !!off || inputs[i][month].trim() !== "" || !(remaining > 0);
      detail.hidden = !action.hidden;
      detail.classList.toggle("invalid",problem);
      detail.querySelector("b").textContent = !Number.isFinite(value) ? "核对" :
        inputs[i][month].trim() || delta === 0 ? days(value) : "—";
      action.textContent = action.hidden ? "填余" : "填余 " + days(remaining) + " 天";
      action.setAttribute("aria-label", action.textContent + "给 " + projectLabel(projects[i]));
    }
    $("totals").classList.toggle("problem", invalid >= 0 || delta < 0);
    $("totals").textContent = invalid >= 0 ? label(record.months[invalid]) +
      (Number.isFinite(sums[invalid]) ? "最多 " + days(target(invalid)) + " 天，请减少 " + days(sums[invalid]-target(invalid)) + " 天" : "请输入有效天数，最多两位小数") :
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
    $("enteredOnly").hidden = !recentCodes.size && projects.length < 3;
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
      const visible = matchesProject(p,q) &&
        (!recentOnly || recentCodes.has(canonical(p.code))) && (!enteredOnly || !!inputs[i][month].trim());
      $("entries").children[i].hidden = !visible;
      if (visible) count++;
    });
    closeSplit();
    const remaining = target(month) - total(month);
    $("splitToggle").hidden = remaining < 2 || splitCandidates().length < 2;
    $("filters").hidden = $("enteredOnly").hidden && $("splitToggle").hidden;
    $("suggestions").hidden = !recentOnly || !suggested.length;
    if (recentOnly) suggested.forEach((p,i) => {
      const visible = matchesProject(p,q);
      $("suggestions").children[i].hidden = !visible;
      if (visible) count++;
    });
    $("hint").textContent = recentOnly ? "只沿用项目，天数按本月实际出勤填写。" :
      "可填 0 天。填满后，其余空白项目自动计 0。";
    $("nothing").textContent = enteredOnly && !q ? "本月还没有填写记录，再点一次「已填」查看全部。" :
      "没有匹配项目，请检查关键词或筛选条件。";
    $("nothing").hidden = count > 0;
  }

  function projectBadge(i) {
    const badge = node("span",null,"badge");
    badge.setAttribute("aria-hidden","true");
    const ns = $("dialArc").namespaceURI;
    const svg = document.createElementNS(ns,"svg"), path = document.createElementNS(ns,"path");
    svg.setAttribute("viewBox","0 0 24 24");
    svg.setAttribute("width","22");
    svg.setAttribute("height","22");
    path.setAttribute("fill","none");
    path.setAttribute("stroke","currentColor");
    path.setAttribute("stroke-width","1.8");
    path.setAttribute("stroke-linecap","round");
    path.setAttribute("stroke-linejoin","round");
    path.setAttribute("d",[
      "M2 12h5l3-8 4 16 3-8h5",
      "M2 8l10-5 10 5-10 5L2 8zm0 4.5 10 5 10-5M2 17l10 5 10-5",
      "M8.5 8.5 12 5l7 7-3.5 3.5zM10 7 6 3 2 7l4 4 4-4M17 14l4 4-4 4-4-4 4-4M4 14a6 6 0 0 0 6 6m-3-8a5 5 0 0 0 5 5m5-10 3-3"
    ][i%3]);
    svg.append(path);
    badge.append(svg);
    return badge;
  }

  function selectMonth(index) {
    month = index;
    resetUndo();
    prepareShortcuts();
    $("next").hidden = index + 1 >= record.months.length;
    $("monthLabel").textContent = label(record.months[index]) + "工时";
    $("months").hidden = true;
    $("monthStrip").hidden = record.months.length === 1;
    const strip = $("monthStrip"), selected = strip.children[index];
    if (selected && !strip.hidden) {
      const bounds = strip.getBoundingClientRect(), current = selected.getBoundingClientRect();
      strip.scrollLeft += (current.left + current.right - bounds.left - bounds.right) / 2;
    }
    $("openMonths").setAttribute("aria-expanded","false");
    $("openMonths").disabled = record.months.length === 1;
    $("openMonths").querySelector("svg").style.display = record.months.length === 1 ? "none" : "";
    $("entries").replaceChildren();
    projects.forEach((p,i) => {
      const card = node("div",null,"entry"), project = node("button",null,"project");
      const copy = node("span",null,"copy");
      const extra = i >= originalCount ? (manual(p) ? " · 手填待核对" : " · 新增") : "";
      copy.append(node("span",p.title,"title"),node("span",p.code + extra,"sub"));
      if (outside(record.months[index].key,p.start,p.end)) copy.append(node("span","本月在项目期外","sub warn"));
      const amount = node("span",null,"value");
      amount.append(node("b"),node("span"," 天 ›"));
      project.setAttribute("aria-haspopup","dialog");
      project.append(projectBadge(i),copy,amount);
      project.onclick = () => openDay(i);
      const fill = node("button",null,"fill");
      fill.onclick = () => {
        const remaining = restFor(i);
        if (remaining >= 0 && remaining <= target(month) && !absent(record.months[index].key)) updateEntry(i,days(remaining));
      };
      card.append(project,fill);
      $("entries").append(card);
    });
    calculate();
    filterProjects();
  }

  function shortMonth(m) {
    return record.months.some(other => other.key.slice(0,4) !== m.key.slice(0,4))
      ? label(m) : Number(m.key.slice(5)) + "月";
  }

  function showEditor() {
    alertUser();
    $("picker").hidden = true;
    $("edit").hidden = false;
    updateMeta();
    $("reviewPane").hidden = true;
    $("editorTitle").textContent = record.returned ? "退回重填" : "我的项目";
    $("meta").hidden = true;
    $("employmentJump").hidden = !info;
    $("months").replaceChildren();
    $("monthStrip").replaceChildren();
    record.months.forEach((m,index) => {
      const tab = node("button",label(m));
      tab.append(node("span"),node("i"),node("small"));
      const shortcut = node("button",shortMonth(m));
      shortcut.append(node("small"));
      $("monthStrip").append(shortcut);
      shortcut.onclick = tab.onclick = () => {
        if (index === month && !$("monthStrip").hidden) return;
        $("filter").value = "";
        selectMonth(index);
        $("openMonths").focus({preventScroll:true});
        $("hero").scrollIntoView({block:"nearest"});
      };
      $("months").append(tab);
    });
    selectMonth(month);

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
      const sum = total(j);
      if (!Number.isFinite(sum) || sum > target(j)) {
        $("filter").value = "";
        selectMonth(j);
        alertUser(label(m) + "合计最多 " + m.days + " 天，请先核对各项目。");
        return false;
      }
      if (absent(m.key) && total(j) > 0) {
        $("filter").value = "";
        selectMonth(j);
        alertUser(label(m) + "不在任职期间，请清空对应天数或核对入离职时间。");
        return false;
      }
    }
    return true;
  }

  function showReview(saved) {
    if (!saved && !$("splitPlan").hidden) {
      $("splitTitle").focus({preventScroll:true});
      $("splitPlan").scrollIntoView({block:"nearest"});
      return;
    }
    if (!saved && (pending || !readyForReview())) return;
    alertUser();
    $("edit").hidden = true;
    $("reviewPane").hidden = false;
    $("meta").hidden = false;
    $("employmentJump").hidden = true;
    $("details").replaceChildren();
    $("reviewMonths").replaceChildren();
    $("reviewMonths").hidden = record.months.length < 2;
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
      const heading = node("h2",label(m) + " · " + days(sum) + "\u00a0天");
      heading.tabIndex = -1;
      summary.append(heading);
      const shortcut = node("button",shortMonth(m));
      shortcut.append(node("small",days(sum) + " 天"));
      shortcut.onclick = () => {
        heading.focus({preventScroll:true});
        card.scrollIntoView({block:"start"});
      };
      $("reviewMonths").append(shortcut);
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
      if (sum !== target(index)) {
        deviations.push(label(m));
        const diff = target(index)-sum;
        shortcut.classList.add("warn");
        shortcut.lastChild.textContent = (diff > 0 ? "还差 " : "超出 ") + days(Math.abs(diff)) + " 天";
        card.append(node("p", "与原表相差 " + days(Math.abs(diff)) + " 天，请按实际出勤核对。","warn"));
      }
      projects.forEach((p,i) => {
        const n = units(inputs[i][index]);
        if (!n && i < originalCount) return;
        const item = node("div",null,"row");
        const caption = node("span",projectLabel(p));
        if (i >= originalCount) caption.append(node("p",manual(p) ? "手填 · 待核对" : "新增项目"));
        if (n > 0 && outside(m.key,p.start,p.end)) {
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
      const totalDays = record.months.reduce((n,_,i) => n + total(i),0);
      $("receipt").append(node("br"), node("span","合计 " + days(totalDays) + " 天 · 提交版本 " + record.version,"sub"),
        node("br"), node("span",stamp(record.submittedAt) + "（北京时间）","sub"));
      $("done").querySelector("h2").focus();
    } else {
      $("reviewTitle").focus();
    }
    window.scrollTo(0,0);
  }

  // A timeout may occur after a successful write. Re-read only; never replay a POST automatically.
  async function reconcile(attempt) {
    if (pending || submissionState !== "verify") return;
    busy(true);
    try {
      const data = await request("form", auth);
      if (data.box !== record.box) throw new Error("无法核对本人项目，请重新打开链接。");
      const decoded = await decode(data,personKey);
      if (attempt && data.version === record.version + 1 && data.submittedAt && !data.returned &&
          data.extrasBox === attempt.extrasBox && JSON.stringify(data.values) === JSON.stringify(attempt.values)) {
        populate(data,decoded);
      } else if (data.version === record.version && data.returned === record.returned && !info && decoded.employment) {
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
    if (pending || submissionState !== "ready" || $("send").disabled || $("check").hidden || $("reviewPane").hidden || !readyForReview()) return;
    alertUser();
    busy(true);
    let attempt, verifyOnce = false;
    try {
      const values = inputs.map(row => row.map(raw => units(raw) / 100));
      const extras = info ? await sealExtras() : {};
      attempt = { ...auth, ...extras, version:record.version, values, confirm:$("confirm").checked };
      const data = await request("submit",attempt);
      if (!validForm(data, projects.length) || data.box !== record.box || !data.submittedAt ||
          data.returned || data.version <= record.version) throw new Error("未能确认提交结果，请先核对状态。");
      if (data.extrasBox !== extras.extrasBox || JSON.stringify(data.values) !== JSON.stringify(values)) throw new Error("提交后数据不一致，请核对最新记录。");
      populate(data,await decode(data,personKey));
    } catch (error) {
      const uncertain = !error.status || error.status >= 500;
      if (error.status === 410) {
        submissionState = "closed";
        clearDraft();
      }
      else if (uncertain || error.status === 409) submissionState = "verify";
      verifyOnce = !!attempt && uncertain;
      alertUser(verifyOnce ? "正在查询提交回执，请勿重复提交。" : error.message, !verifyOnce && submissionState === "verify");
    } finally { busy(false); }
    // An ambiguous response can trigger a single readback, never a second write.
    if (verifyOnce) await reconcile(attempt);
  }

  function enableInvitation() {
    $("restore").hidden = true;
    $("login").hidden = $("privacy").hidden = false;
    alertUser();
    pruneDrafts();
    $("identity").onsubmit = openForm;
    $("open").disabled = false;
  }
  if (!id || !window.crypto || !crypto.subtle || !window.TextEncoder || !window.AbortController) {
    $("login").hidden = $("privacy").hidden = true;
    $("opening").hidden = true;
    alertUser(!id ? "无法识别填报任务，请重新打开群里的完整链接。" :
      "当前浏览器不支持安全填报，请更新微信，或复制完整链接到系统浏览器打开。");
    return;
  }
  $("opening").hidden = true;
  if (secret) {
    enableInvitation();
  } else {
    $("login").hidden = $("privacy").hidden = true;
    $("restore").hidden = false;
    alertUser("填报链接不完整，请从群里复制完整链接。");
    const field = $("inviteText");
    $("restoreLink").onclick = () => {
      if (secret || pending) return;
      const part = fromMessage(field.value);
      field.value = "";
      if (!part) return alertUser("没有找到本次任务的完整链接。请核对月份，保留 # 和后面的全部内容。");
      secret = part;
      enableInvitation();
      $("name").focus();
    };
    window.addEventListener("pagehide", () => { field.value = ""; });
  }
  $("exit").onclick = sessionReset;
  $("next").onclick = () => {
    if (month + 1 >= record.months.length) return;
    $("filter").value = "";
    selectMonth(month + 1);
    $("openMonths").focus({preventScroll:true});
    $("hero").scrollIntoView({block:"start"});
  };
  $("openMonths").onclick = () => {
    $("months").hidden = !$("months").hidden;
    $("monthStrip").hidden = !$("months").hidden;
    if ($("months").hidden) {
      const strip = $("monthStrip"), selected = strip.children[month];
      const a = strip.getBoundingClientRect(), b = selected.getBoundingClientRect();
      strip.scrollLeft += (b.left + b.right - a.left - a.right) / 2;
    }
    $("openMonths").setAttribute("aria-expanded",String(!$("months").hidden));
  };
  $("employmentJump").onclick = () => {
    if (!$("changeDeparture").hidden) $("changeDeparture").focus({preventScroll:true});
    $("employment").scrollIntoView({block:"center"});
  };
  $("searchToggle").onclick = () => {
    setSearch($("filter").hidden);
    if (!$("filter").hidden) $("filter").focus();
    filterProjects();
  };
  $("filter").oninput = filterProjects;
  $("undo").onclick = undoEntry;
  $("splitToggle").onclick = openSplit;
  $("splitCancel").onclick = () => { closeSplit(); $("splitToggle").focus(); };
  $("splitApply").onclick = applySplit;
  $("daySheet").oncancel = e => { e.preventDefault(); closeDay(); };
  $("daySheet").onkeydown = e => {
    if (e.key === "Escape") { e.preventDefault(); closeDay(); }
    if (e.key === "Enter" && e.target === $("amount")) { e.preventDefault(); finishAmount(false); }
    if (e.key === "Tab" && $("daySheet").classList.contains("fallback")) {
      const controls = [...$("daySheet").querySelectorAll("button:not([hidden]):enabled,input")]
        .filter(el => el.getClientRects().length);
      const first = controls[0], last = controls[controls.length-1];
      if (e.shiftKey && e.target === first) { e.preventDefault(); last.focus(); }
      if (!e.shiftKey && e.target === last) { e.preventDefault(); first.focus(); }
    }
  };
  $("cancelDay").onclick = closeDay;
  $("finishDay").onclick = () => finishAmount(false);
  $("nextDay").onclick = () => finishAmount(true);
  $("removeProject").onclick = () => removeProject(editIndex);
  $("amount").oninput = previewAmount;
  $("fillAmount").onclick = () => {
    const remaining = restFor(editIndex);
    if (remaining >= 0 && remaining <= target(month)) {
      $("amount").value = days(remaining);
      $("amount").select();
      previewAmount();
    }
  };
  if (document.createElement) {
    for (const key of ["1","2","3","4","5","6","7","8","9",".","0","erase"]) {
      const button = node("button",key === "erase" ? "⌫" : key);
      if (key === "erase" || key === ".") button.setAttribute("aria-label",key === "." ? "小数点" : "删除一位");
      button.onmousedown = e => e.preventDefault();
      button.onclick = () => typeDigit(key);
      $("digits").append(button);
    }
  }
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
    const adapt = () => {
      const keyboard = viewport.scale <= 1.05 && viewport.height < window.innerHeight - 120;
      document.body.classList.toggle("typing",keyboard);
      $("daySheet").style.setProperty("--keyboardInset",Math.max(0,window.innerHeight-viewport.height-viewport.offsetTop)+"px");
      $("daySheet").style.setProperty("--availableHeight",viewport.height+"px");
    };
    viewport.addEventListener("resize",adapt);
    viewport.addEventListener("scroll",adapt);
    adapt();
  }
  $("review").onclick = () => showReview(false);
  $("modify").onclick = $("back").onclick = showEditor;
  $("confirm").onchange = reviewControls;
  $("send").onclick = submit;
  $("reload").onclick = () => reconcile();
  window.addEventListener("beforeunload", event => {
    if ((editIndex >= 0 && $("amount").value !== inputs[editIndex][month]) ||
        (dirty && !pending && !cache?.saved && submissionState !== "closed")) {
      event.preventDefault();
      event.returnValue = "";
    }
  });
  window.addEventListener("pageshow", event => { if (event.persisted) location.reload(); });
})();
`;
