import {test} from "node:test";
import assert from "node:assert/strict";
import {once} from "node:events";
import {createRequire} from "node:module";
import {createHash,generateKeyPairSync,sign,randomUUID} from "node:crypto";
import {server} from "./bridge.mjs";
import {cloudTools} from "./tools.mjs";
const pair=generateKeyPairSync("ec",{namedCurve:"prime256v1"});
const issuer=pair.publicKey.export({type:"spki",format:"der"}).toString("base64");
const clock=()=>Math.floor(Date.now()/1000);
const field=(label,kind="text",options=[])=>({id:randomUUID(),kind,label,options,required:true});
const fields=[field("模拟编号"),field("时长","number"),field("开始日期","date"),field("结束日期","date"),field("方式","choice",["线上","线下"])];
const [a,b,c,d,e]=fields.map(f=>f.id);
const values={[a]:"样本",[b]:"0",[c]:"2028-02-29",[d]:"2028-03-01",[e]:"线上"};
const json={"Content-Type":"application/json"};
function signEnvelope(data,owner,action,id){
  const now=clock();
  const claims={v:1,aud:"hours-wx-collect",id:id.replaceAll("-",""),owner,action,iat:now,exp:now+90,
      digest:createHash("sha256").update(data).digest("hex")};
  const segment=Buffer.from(JSON.stringify(claims)).toString("base64url");
  return segment+"."+sign("sha256",Buffer.from(segment),{key:pair.privateKey,dsaEncoding:"ieee-p1363"}).toString("base64url");
}
async function fixture(t,enabled=true){
  const rows=new Map(), tools={ready:async()=>true,read:async task=>structuredClone(rows.get(task)),
    async write(row){
      if(row.revision!==(rows.get(row.task)?.revision??0)+1)return false;
      rows.set(row.task,structuredClone(row));return true;
    }};
  // Local root is discovered after bind. Use a forwarding HTTP fixture with
  // an isolated browser origin supplied through the explicit host parameter.
  const origin="https://local.test";
  const http=server({origin,issuer,store:{},tools:enabled?tools:undefined});
  http.listen(0,"127.0.0.1");await once(http,"listening");
  t.after(()=>{http.close();http.closeAllConnections();});
  const host="http://127.0.0.1:"+http.address().port;
  const route="/collect/tools/",url=host+route;
  const id=randomUUID(), form={id,title:"测试 <img onerror=alert(1)>",deadline:clock()+172800,fields};
  function admin(operation,payload={id},owner="a".repeat(64),tamper=false){
    const body=JSON.stringify({kind:"department-tool-v1",operation,payload});
    const grant=signEnvelope(body,owner,({publish:"create",list:"status",close:"close"})[operation],payload.id);
    return fetch(url+"manage/"+operation,{method:"POST",headers:{...json,"X-Hours-Grant":grant},body:body+(tamper?" ":"")});
  }
  const post=(op,body,from=origin)=>fetch(url+op,{method:"POST",headers:{...json,Origin:from},body:JSON.stringify({id,...body})});
  return {url,origin,host,route,id,form,admin,post,rows};
}

test("no tools access on a legacy deployment; verified schema and immutable owner-bound publication",async t=>{
  const legacy=await fixture(t,false);
  assert.equal((await fetch(legacy.url+"ready")).status,503);
  const {url,origin,route,form,id,admin,post}=await fixture(t);
  assert.deepEqual(await (await fetch(url+"ready")).json(),{kind:"department-tool-v1"});
  assert.equal((await admin("publish",{...form,token:"x"})).status,400);
  assert.equal((await admin("publish",{...form,fields:[fields[0],fields[0]]})).status,400);
  assert.equal((await admin("publish",{...form,deadline:clock()-1})).status,400);
  assert.equal((await admin("publish",form,undefined,true)).status,403);
  for(let i=0;i<2;i++)assert.deepEqual(await (await admin("publish",form)).json(),{id,url:origin+route+id});
  assert.equal((await admin("publish",{...form,title:"altered"})).status,409);
  assert.equal((await admin("list",{id},"b".repeat(64))).status,404);
  assert.equal((await post("manage/list",{})).status,403);
  assert.equal((await post("form",{},"https://other.test")).status,403);
  assert.deepEqual(await (await post("form",{})).json(),form);
  assert.equal((await post("submit",{request:randomUUID(),values,owner:"other"})).status,400);
});

test("server checks amounts, paired dates, options and mandatory fields. Same receipt survives retry and closure",async t=>{
  const {admin,post,form}=await fixture(t);
  assert.equal((await admin("publish",form)).status,200);
  for(const change of [{[a]:""},{[b]:"1.456"},{[b]:"-1"},{[c]:"2027-02-29"},{[d]:"2027-01-01"},{[e]:"?"},{ignored:"x"}])
    assert.equal((await post("submit",{request:randomUUID(),values:{...values,...change}})).status,400);
  const payload={request:randomUUID(),values};
  const results=await Promise.all([payload,payload,{...payload,request:randomUUID()}].map(p=>post("submit",p)));
  for (const r of results)assert.deepEqual(await r.json(),{received:true});
  assert.deepEqual(await (await post("form",{})).json(),form);
  assert.equal((await post("submit",{...payload,values:{...values,[a]:"更改"}})).status,409);
  const snapshot=await (await admin("close")).json();
  assert.equal(snapshot.items.length,2);assert.equal(snapshot.closed,true);
  assert.deepEqual(await (await admin("list")).json(),snapshot);
  assert.equal((await post("form",{})).status,410);
  assert.equal((await post("submit",payload)).status,200);
  assert.equal((await post("submit",{...payload,request:randomUUID()})).status,410);
  assert.equal((await admin("publish",form)).status,409);
});

test("cloud table is isolated and stale conditional updates are never reported as success",async()=>{
  const task=randomUUID(),owner="c".repeat(64);
  let count=0;
  const s=cloudTools({envId:"local-test",apiKey:randomUUID(),fetchImpl:async(raw,options)=>{
    count++;const url=new URL(raw);
    assert.equal(url.pathname,"/v1/rdb/rest/department_tools_v1");
    assert.equal(options.redirect,"error");
    if(options.method==="PATCH"){
      assert.equal(url.searchParams.get("revision"),"eq.1");
      assert.equal(url.searchParams.get("owner"),"eq."+owner);
      assert.equal(url.searchParams.get("task"),"eq."+task);
    }
    return Response.json([]);
  }});
  assert.equal(await s.ready(),true);
  assert.equal(await s.write({task,owner,revision:2,snapshot:{}}),false);
  assert.equal(count,2);
});

for(const [engine,executablePath,os,colorScheme] of [["chromium",process.env.HOURS_CHROMIUM,"Linux; Android 14; Mobile","light"],
   ["webkit",process.env.HOURS_WEBKIT,"iPhone; CPU iPhone OS 18_6 like Mac OS X","dark"]]){
  test(engine+" mobile layout, same-origin only, response loss and receipt replay",{skip:!executablePath,timeout:30000},async t=>{
    const {admin,form,host,origin,route,id}=await fixture(t);
    assert.equal((await admin("publish",form)).status,200);
    const browser=await createRequire(import.meta.url)("playwright")[engine].launch({executablePath});
    t.after(()=>browser.close());
    const page=await browser.newPage({viewport:{width:320,height:640},colorScheme,isMobile:true,hasTouch:true,
      userAgent:"Mozilla/5.0 ("+os+") AppleWebKit/605.1.15 Mobile MicroMessenger/8.0.68"});
    page.setDefaultTimeout(6500);
    const errors=[];let lose=true;
    page.on("pageerror",e=>errors.push(e.name));
    await page.route("**/*",async handler=>{
      const request=handler.request(),addr=new URL(request.url());
      if(addr.origin!==origin||!addr.pathname.startsWith(route)){errors.push("outbound");return handler.abort();}
      const res=await fetch(host+addr.pathname+addr.search,{method:request.method(),headers:request.headers(),body:request.postData()??undefined});
      if(addr.pathname.endsWith("/submit") && lose && res.ok){lose=false;return handler.abort();}
      await handler.fulfill({status:res.status,headers:Object.fromEntries(res.headers),body:await res.text()});
    });
    await page.goto(origin+route+id+"?from=groupmessage");
    await page.locator("input").first().waitFor();
    assert.equal(await page.locator("img").count(),0);
    assert.equal(await page.evaluate(()=>document.documentElement.scrollWidth<=window.innerWidth),true);
    for (const [k,v] of Object.entries(values)) {
      const box=page.locator('[id="'+k+'"]');if(k===e)await box.selectOption(v);else await box.fill(v);
    }
    await page.locator("#action").click();
    await page.getByText("重试原提交",{exact:true}).click();
    await page.getByText("已收到你的填报").waitFor();
    await page.reload();await page.getByText("已收到你的填报").waitFor();
    assert.equal((await (await admin("list")).json()).items.length,1);
    assert.deepEqual(errors,[]);
  });
}

let PGlite;
try { ({PGlite}=createRequire(import.meta.url)("@electric-sql/pglite")); }
catch(error) { if(error.code!=="MODULE_NOT_FOUND") throw error; }
test("test roles cannot read tools or alter hours. A closed form is immutable",
  {skip:!PGlite && "Optional PGlite not installed"},async t=>{
    const db=new PGlite();
    t.after(()=>db.close());
    const {readFile}=await import("node:fs/promises");
    await db.exec("CREATE ROLE anon; CREATE ROLE authenticated; CREATE ROLE service_role;");
    await db.exec(await readFile(new URL("./schema.sql",import.meta.url),"utf8"));
    await db.exec(await readFile(new URL("./tools.sql",import.meta.url),"utf8"));
    for(const role of ["anon","authenticated"]){
      await db.exec("SET ROLE "+role);
      await assert.rejects(db.query("SELECT * FROM department_tools_v1"),{code:"42501"});
      await db.exec("RESET ROLE");
    }
    await db.exec("SET ROLE service_role");
    const task=randomUUID(),deadline=clock()+86400,owner="b".repeat(64);
    const snapshot={form:{id:task,deadline,fields,title:"模拟数据"},items:[],closed:false};
    await db.query("INSERT INTO department_tools_v1 VALUES($1,$2,1,$3,$4)",[task,owner,deadline,JSON.stringify(snapshot)]);
    assert.equal((await db.query("SELECT COUNT(*) AS n FROM hours_wx_collect")).rows[0].n,0);
    await assert.rejects(db.query("UPDATE department_tools_v1 SET owner=$1",["a".repeat(64)]),{code:"42501"});
    await assert.rejects(db.query("UPDATE department_tools_v1 SET revision=3"),/stale/);
    await db.query("UPDATE department_tools_v1 SET revision=2,snapshot=$1",[JSON.stringify({...snapshot,closed:true})]);
    await assert.rejects(db.query("UPDATE department_tools_v1 SET revision=3"),/stale/);
  });
