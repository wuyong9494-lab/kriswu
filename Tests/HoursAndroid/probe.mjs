// Run against a temporary AOSP WebView. The only user records are generated in local.mjs.
import { fixture } from "./local.mjs";
import { execFileSync } from "node:child_process";
import { writeFileSync } from "node:fs";
import { setTimeout as sleep } from "node:timers/promises";
const adb = (...args) => execFileSync("adb",args,{stdio:["ignore","pipe","pipe"],maxBuffer:8e6, timeout:15000});
let stage = "setup";
const mark = value => { stage=value; console.log("Android hours:",value); };
const check = value => { if (!value) throw Error("Check failed"); };
async function until(fn, attempts=60) {
  for (let i=0;i<attempts;i++) {
    const value = await fn();
    if (value) return value;
    await sleep(250);
  }
  throw Error("Timeout");
}
async function connect(dark) {
  const pkg="test.local.hours";
  adb("shell","am","force-stop",pkg);
  adb("shell","am","start","-W","-n",pkg+"/.Hours","--ez","dark",dark?"true":"false");
  const pid=await until(()=>{ try {return adb("shell","pidof",pkg).toString().trim()} catch {} });
  check(/^\d+$/.test(pid));
  adb("forward","tcp:18386","localabstract:webview_devtools_remote_"+pid);
  const target=await until(async()=>{
    try {
      const result=await fetch("http://127.0.0.1:18386/json/list",{signal:AbortSignal.timeout(1500)});
      const pages=await result.json();
      return pages.find(p=>p.url.startsWith("http://127.0.0.1:18385/hours/") && p.webSocketDebuggerUrl);
    } catch {}
  });
  const ws=new WebSocket("ws://127.0.0.1:18386"+new URL(target.webSocketDebuggerUrl).pathname);
  await new Promise((ok,fail)=>{ ws.onopen=ok; ws.onerror=fail; });
  let id=0;
  const pending=new Map();
  ws.onmessage=event=>{
    const m=JSON.parse(event.data);
    if(pending.has(m.id)) { pending.get(m.id)(m); pending.delete(m.id); }
  };
  const evaluate=async expression=>{
    const reply=await new Promise((ok,fail)=>{
      const tid=setTimeout(()=>fail(Error("WebView timed out")),8000);
      pending.set(++id,result=>{clearTimeout(tid);ok(result)});
      ws.send(JSON.stringify({id,method:"Runtime.evaluate",params:{expression,returnByValue:true}}));
    });
    check(reply.result && !reply.result.exceptionDetails);
    return reply.result.result.value;
  };
  return {
    evaluate, close:()=>ws.close(),
    tap:async (x,y)=>adb("shell","input","tap",String(x),String(y)),
    back:async ()=>adb("shell","input","keyevent","KEYCODE_BACK"),
    snap:async file=>writeFileSync("proof/"+file+".png",adb("exec-out","screencap","-p"))
  };
}

async function run(session,dark) {
  const {evaluate:ev,snap} = session;
  const wait=expr=>until(()=>ev(expr));
  const shot=async file=>{
    await sleep(600);
    check(await ev("document.documentElement.scrollWidth <= innerWidth + 1"));
    await snap(file);
  };
  const tap=async selector=>{
    const find="document.querySelector("+JSON.stringify(selector)+")";
    await wait("!!"+find+"?.getClientRects().length && !"+find+".disabled");
    await ev(find+".scrollIntoView({block:'nearest',inline:'nearest'})");
    await sleep(350);
    const point=await ev("(()=>{const b="+find+", r=b.getBoundingClientRect(), x=(r.left+r.right)/2,y=(r.top+r.bottom)/2,d=devicePixelRatio;return b.contains(document.elementFromPoint(x,y)) ? [Math.round(x*d)+window.fixtureOrigin[0],Math.round(y*d)+window.fixtureOrigin[1]] : null;})()");
    check(point);
    await session.tap(...point);
    await sleep(310);
  };
  mark("WebView "+(dark?"dark":"light"));
  await wait("window.fixtureOrigin && document.readyState==='complete' && document.getElementById('open')?.disabled===false");
  check(await ev("!!crypto.subtle && /Android/.test(navigator.userAgent)"));
  check((await ev("matchMedia('(prefers-color-scheme: dark)').matches"))===dark);
  mark("identity");
  await ev("document.getElementById('name').value='测试人员';document.getElementById('employee').value='0012';true");
  await tap("#open");
  await wait("document.querySelector('#entries .project')?.offsetHeight>0");
  await shot(dark?"03-editor-dark":"01-editor-light");
  mark("day sheet");
  await tap("#entries .project");
  await wait("document.querySelector('#daySheet').hasAttribute('open')");
  if (!dark) {
    await tap("#digits button:nth-child(8)");
    await wait("document.getElementById('amount').value==='8'");
    await shot("02-day-light");
    mark("Android Back cancels the unconfirmed edit");
    await session.back();
    await wait("!document.querySelector('#daySheet').hasAttribute('open') && !document.getElementById('edit').hidden");
    check(await ev("document.querySelector('#dialTotal').textContent==='0' && !document.querySelector('main').inert"));
    return;
  }
  mark("entry via digit pad");
  await tap("#digits button:nth-child(1)");
  await tap("#digits button:nth-child(2)");
  await wait("document.getElementById('amount').value==='12'");
  await tap("#nextDay");
  await wait("document.getElementById('amount').value===''");
  await tap("#digits button:nth-child(9)");
  await shot("04-day-dark");
  await tap("#finishDay");
  await wait("document.getElementById('dialTotal').textContent==='21'");
  mark("review");
  await tap("#review");
  await wait("!document.getElementById('reviewPane').hidden && !document.getElementById('send').disabled");
  await shot("05-review");
  mark("submit");
  await tap("#send");
  await wait("document.getElementById('done').offsetHeight>0 && document.getElementById('receipt').textContent.includes('已计入')");
  await shot("06-receipt");
}

let service;
try {
  service=await fixture();
  adb("reverse","tcp:18385","tcp:18385");
  for(const dark of [false,true]) {
    mark("connect");
    const session=await connect(dark);
    try { await run(session,dark); } finally { session.close(); }
  }
  mark("D1 row count and exact values");
  check(await service.verify());
  mark("Passed both themes, Back, receipt and one submission [12,9]");
} catch {
  console.error("WebView test failed at", stage);
  process.exitCode=1;
} finally {
  service?.close();
}
