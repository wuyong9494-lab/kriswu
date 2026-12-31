import {randomBytes} from "node:crypto";

// A single origin and no external scripts, fonts, cookies or worker endpoints.
function mobile() {
  const id=location.pathname.split("/").pop(), $=s=>document.getElementById(s);
  const form=$("form"), status=$("status"), action=$("action"), title=$("title");
  const codes={400:"请核对必填项、数字和日期范围。",403:"请从原邀请重新打开。",404:"找不到这份表单，请向发起人核对。",409:"内容有变化，请向发起人核对回执后再试。",410:"收集已结束，请联系发起人。",413:"已达到收集上限，请联系发起人。"};
  let schema, pending=null, busy=false, complete=false;
  const cacheKey="dept-receipt-"+id;
  const uuid=()=>{
    const bytes=crypto.getRandomValues(new Uint8Array(16));
    bytes[6]=(bytes[6]&15)|64;bytes[8]=(bytes[8]&63)|128;
    return [...bytes].map((n,i)=>([4,6,8,10].includes(i)?"-":"")+("0"+n.toString(16)).slice(-2)).join("");
  };
  const receipt=()=>{try{return sessionStorage.getItem(cacheKey);}catch{return null;}};
  const save=v=>{try {sessionStorage.setItem(cacheKey,v);}catch{}};
  const post=async(op,data)=>{
    const controller=new AbortController(), timeout=setTimeout(()=>controller.abort(),12000);
    try {
      const r=await fetch("/collect/tools/"+op,{method:"POST",headers:{"Content-Type":"application/json"},
        body:JSON.stringify(data),credentials:"omit",redirect:"error",signal:controller.signal,cache:"no-store"});
      if(r.headers.get("X-Department-Tools")!=="v1") throw 503;
      if(!r.ok) throw r.status;
      return await r.json();
    } finally {clearTimeout(timeout);}
  };
  function field(f) {
    const label=document.createElement("label"), node=document.createElement(f.kind==="choice"?"select":"input");
    label.textContent=f.label+(f.required?"":"（选填）");
    node.id=f.id;node.required=f.required;node.autocomplete="off";node.maxLength=500;
    if(f.kind==="choice"){
      node.add(new Option("请选择",""));
      for(const o of f.options) node.add(new Option(o,o));
    } else if(f.kind==="number"){
      node.inputMode="decimal";node.pattern="(0|[1-9][0-9]{0,5})(\\.[0-9]{1,2})?";
      node.placeholder="0 至 999999.99，最多两位小数";
    } else if(f.kind==="date"){node.type="date";node.min="1900-01-01";node.max="2199-12-31";}
    label.append(node);$("fields").append(label);
    node.oninput=()=>{node.setCustomValidity("");status.textContent="";update();};
  }
  function update(){
    const required=schema.fields.filter(f=>f.required);
    const filled=required.filter(f=>$(f.id).value.trim() && $(f.id).validity.valid).length;
    $("progress").textContent="必填 "+filled+" / "+required.length;
    $("bar").value=filled/required.length;
  }
  function done(){
    complete=true; save("ok");pending=null;
    $("fields").replaceChildren();$("bar").hidden=true;$("progress").textContent="已提交";
    title.textContent="已收到你的填报";$("deadline").textContent="";status.textContent="这次填写已保存，无需重复提交。";
    action.hidden=true;window.scrollTo(0,0);
  }
  async function next(e){
    e?.preventDefault();
    if(busy||complete) return;
    busy=true;action.disabled=true;status.textContent="";
    try {
      if(!schema) {
        if(receipt()==="ok"){done();return;}
        action.textContent="正在打开…";
        const value=await post("form",{id});
        if(value.id!==id||!Array.isArray(value.fields)) throw 503;
        title.textContent=value.title;
        $("deadline").textContent="截止 "+new Date(value.deadline*1000).toLocaleString("zh-CN",{hour12:false});
        value.fields.forEach(field); schema=value;update();
      } else {
        for(const f of schema.fields){
          const node=$(f.id);
          node.setCustomValidity(f.required&&!node.value.trim()?"请填写这一项":"");
        }
        if(!form.reportValidity())return;
        if(!pending) {
          const values={};for(const f of schema.fields)values[f.id]=$(f.id).value.trim();
          pending={id,request:receipt()||uuid(),values};save(pending.request);
        }
        action.textContent="正在提交…";$("fields").disabled=true;
        const result=await post("submit",pending);
        if(result.received!==true) throw 503;
        done();
      }
    } catch(code) {
      if(code===400){pending=null;$("fields").disabled=false;}
      status.textContent=codes[code]||(schema?"还未确认结果，请点下方重试原提交，不要关闭页面。":"暂时无法连接，请检查网络后重试。");
      if([403,404,409,410,413].includes(code))action.hidden=true;
    } finally {
      busy=false;action.disabled=false;
      action.textContent=!schema?"重新打开":pending?"重试原提交":"提交填报";
    }
  }
  form.onsubmit=next;next();
}

export function toolPage(headers) {
  const nonce=randomBytes(18).toString("base64");
  const policy="default-src 'none'; script-src 'nonce-"+nonce+"'; style-src 'nonce-"+nonce+"'; connect-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'";
  return new Response(`<!doctype html><html lang="zh-CN"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover"><title>部门工作台 · 测试填报</title>
<style nonce="${nonce}">
:root{color-scheme:light dark;--bg:#f1f5fc;--fg:#112443;--muted:#486080;--paper:#fff;--stroke:#b5c4d9;--accent:#214dad;--on:white}
@media(prefers-color-scheme:dark){:root{--bg:#091325;--fg:#edf5ff;--muted:#b1c5e0;--paper:#16233c;--stroke:#465b7c;--accent:#b0caff;--on:#0b2144}}
*{box-sizing:border-box}body{margin:0 auto;padding:16px 16px calc(22px + env(safe-area-inset-bottom));max-width:592px;font:17px/1.55 system-ui,sans-serif;color:var(--fg);background:var(--bg);overflow-wrap:anywhere}
header{background:radial-gradient(ellipse 100% 70% at 68% 150%,#142344 96%,#91c7ff 97%,#4779c3 98%,transparent 100%),linear-gradient(115deg,#12234b,#285391);color:white;border-radius:24px;padding:22px 22px 32px}small{display:flex;justify-content:space-between;color:#d2e4ff}h1{font-size:1.65em;line-height:1.28;margin:19px 0 8px}#deadline{font-size:.88em}
progress{width:100%;height:6px;accent-color:#94eaff}p{color:var(--muted);font-size:.89em;margin:16px 4px}fieldset{margin:0;padding:0;border:none;min-width:0}label{display:block;margin:0 0 20px;font-weight:600}input,select,button{margin-top:8px;display:block;width:100%;min-width:0;max-width:100%;font:inherit;font-weight:400;color:inherit;background:var(--paper);border:1px solid var(--stroke);border-radius:15px;padding:12px;min-height:50px}
:focus-visible{outline:3px solid var(--accent);outline-offset:2px}button{background:var(--accent);color:var(--on);border:none;font-weight:650;min-height:54px}button:disabled{opacity:.7}[hidden],:empty#status{display:none}#status{font-weight:600;color:var(--fg)}
</style></head><body>
<header><small>部门工作台<span id="progress">测试填报</span></small><h1 id="title">打开填报表</h1><div id="deadline"></div><progress id="bar" value="0" max="1"></progress></header>
<p>仅限模拟数据。请勿填写真实姓名、工号或内部资料。持有链接的人可提交，管理员可查看。</p>
<form id="form"><fieldset id="fields"></fieldset><p id="status" role="status"></p><button id="action" type="submit">重新打开</button></form>
<noscript>请使用支持 JavaScript 的浏览器打开邀请链接。</noscript>
<script nonce="${nonce}">(${mobile.toString()})();</script></body></html>`,{headers:{...headers,"Content-Type":"text/html; charset=utf-8","Content-Security-Policy":policy}});
}
