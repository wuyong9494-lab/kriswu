import {test} from "node:test";
import assert from "node:assert/strict";
import {DatabaseSync} from "node:sqlite";
import {once} from "node:events";
import {server} from "./bridge.mjs";
import {createHash,generateKeyPairSync,sign} from "node:crypto";
import workerApp from "../src/testing.js";
import {makeEnv,schemaSql} from "../test/media-fixture.mjs";
const random=()=>crypto.randomUUID().replaceAll("-","");
const origin="https://demo.test";
const worker="https://wumind-bulling-gateway-test.wuyong9494.workers.dev";
const auth={id:random(),device:random(),proof:random()+random()};
const submit={...auth,values:[[21,23]],version:0,confirm:false};
const pair=generateKeyPairSync("ec",{namedCurve:"prime256v1"});
const issuer=pair.publicKey.export({type:"spki",format:"der"}).toString("base64");
async function site(t,store={},tools) {
  const endpoint=server({origin,store,issuer,tools});
  endpoint.listen(0,"127.0.0.1");
  await once(endpoint,"listening");
  t.after(()=>{endpoint.close();endpoint.closeAllConnections();});
  const base="http://127.0.0.1:"+endpoint.address().port;
  const post=(route,body=auth,headers={})=>fetch(base+"/collect/"+route,{
    method:"POST",headers:{Origin:origin,"Content-Type":"application/json",...headers},
    body:JSON.stringify(body)
  });
  return {base,post};
}
test("colleague page and cover use only the local route and keep CSP and link recovery",async t=>{
  const {base}=await site(t,()=>{throw Error();});
  const r=await fetch(base+"/collect/"+auth.id+"?from=groupmessage");
  assert.equal(r.status,200);
  assert.ok(r.headers.get("content-security-policy").includes("connect-src 'self'"));
  const html=await r.text();
  assert.ok(!html.includes("workers.dev")&&!html.includes(auth.id));
  assert.ok(html.includes('fetch("/collect/"')&&html.includes("invitationPart(link.hash)"));
  assert.match(html,/测试环境/);
  assert.equal((await fetch(base+"/collect/cover-v2.png")).headers.get("content-type"),"image/png");
  assert.equal((await fetch(base+"/collect/"+auth.id,{method:"HEAD"})).status,200);
});
test("no organizer, extra fields, invalid requests, redirects, foreign origins or oversized bodies",async t=>{
  let calls=0;
  const {post}=await site(t,{read(){calls++;throw Error();}});
  for(const action of ["status","access","delete","create","form?x=1","submit/","enhance","close","return"])
    assert.equal((await post(action)).status,404);
  for(const extra of [{origin:"https://different.test"},{authorization:"invalid"}])
    assert.equal((await post("form",auth,extra)).status,403);
  assert.equal((await post("form",{...auth,secret:"unused"})).status,400);
  assert.equal((await post("form",{...auth,more:"x".repeat(2049)})).status,413);
  assert.equal((await post("submit",{...submit,values:[["3"]]})).status,400);
  assert.equal(calls,0);
});
test("Testing issuer to CloudBase: grants bind exact bytes, real project flow stays in one task",async t=>{
  const db=new DatabaseSync(":memory:");
  t.after(()=>db.close());
  db.exec(schemaSql);
  const {DB}=makeEnv(db), ref=random(), deadline=Math.floor(Date.now()/1000)+6000;
  const sha=data=>createHash("sha256").update(data).digest("hex");
  const session=random();
  db.prepare("INSERT INTO users(id,token_hash) VALUES(?,?)").run("WM-000001",sha(session));
  const env={DB,DUTY_HOURS_ADMIN_IDS:"WM-000001",
    DUTY_HOURS_SIGNING_KEY_V1:pair.privateKey.export({type:"pkcs8",format:"der"}).toString("base64")};
  const issue=async(action,bytes)=>{
    const req=new Request(worker+"/v1/hours/wx-grant",{method:"POST",
      headers:{"Content-Type":"application/json",Authorization:"Bearer "+session},
      body:JSON.stringify({id:auth.id,action,digest:sha(bytes)})});
    const r=await workerApp.fetch(req,env);
    assert.equal(r.status,200);
    return (await r.json()).grant;
  };
  let row=null;
  const {base,post}=await site(t,{
    read:async()=>row,write:async(_,next)=>{row=structuredClone(next);return true;}
  });
  const send=(action,body,grant,headers={})=>fetch(base+"/collect/manage/"+action,{
    method:"POST",body,headers:{"Content-Type":"application/json","X-Hours-Grant":grant,...headers}
  });
  const manage=async (action,fields={})=>{
    const body=JSON.stringify({id:auth.id,format:2,...fields});
    const grant=await issue(action,body);
    const r=await send(action,body,grant);
    assert.equal(r.headers.get("x-hours-result"),"collection-v1");
    assert.equal(r.status,200);return r.json();
  };
  const query=JSON.stringify({id:auth.id,format:2});
  const ticket=await issue("status",query);
  const ordinary=await workerApp.fetch(new Request(worker+"/v1/hours/wx-grant",{
    method:"POST",headers:{"Content-Type":"application/json",Authorization:"Bearer "+session},
    body:JSON.stringify({id:auth.id,action:"transfer",digest:sha(query)})
  }),env);
  assert.equal(ordinary.status,400);
  assert.equal((await send("transfer",query,ticket)).status,403);
  assert.equal((await send("delete",query,ticket)).status,403);
  assert.equal((await send("status",query+" ",ticket)).status,403);
  assert.equal((await send("status",query,ticket,{Origin:origin})).status,403);
  assert.equal((await send("status",query,ticket+"a")).status,403);
  assert.equal((await send("status",query,ticket)).status,404);
  const box=btoa(random()+random());
  await manage("create",{members:[{ref,proof:auth.proof,count:1,box}],months:[{key:"2026-11",days:21},{key:"2026-12",days:23}],deadline});
  await manage("enhance",{catalogBox:box,members:[{ref,infoBox:box}]});
  assert.equal((await (await post("form")).json()).version,0);
  const payload={...submit,extrasBox:box,addedCount:0};
  assert.equal((await post("submit",{...payload,confirm:true,values:[[21,24]]})).status,400);
  assert.equal((await post("submit",{...payload,values:[[0,1]]})).status,422);
  assert.equal((await post("submit",payload)).status,200);
  assert.equal((await post("submit",payload)).status,409);
  const nextDevice=random();
  assert.equal((await post("form",{...auth,device:nextDevice})).status,423);
  const report=await manage("status");
  assert.deepEqual(report.members[0].values,submit.values);
  await manage("return",{ref,version:report.members[0].version});
  const again=await (await post("form",{...auth,device:nextDevice})).json();
  assert.equal(again.returned,true);
  assert.equal(again.values,null);
  assert.equal((await post("submit",{...payload,device:nextDevice,version:again.version})).status,200);
  const final=await manage("status");
  await manage("close",{deadline,versions:{[ref]:final.members[0].version}});
  assert.equal((await post("form")).status,410);
  await manage("delete");
  assert.equal(row.tombstone,true);
});
test("ambiguous POSTs are never repeated and storage errors stay private",async t=>{
  let calls=0;
  const {post}=await site(t,{async read(){calls++;throw Error("sensitive");}});
  const r=await post("submit",submit);
  assert.equal(r.status,503);
  assert.doesNotMatch(await r.text(),/sensitive|timeout|https/);
  assert.equal(calls,1);
});

test("only an exact server-issued transfer grant imports a task and returns the verified digest",async t=>{
  const sha=data=>createHash("sha256").update(data).digest("hex");
  const id=auth.id, owner=sha(random()), iat=Math.floor(Date.now()/1000);
  const snapshot={
    tasks:[[id,owner,sha(random()),JSON.stringify([{key:"2026-12",days:23}]),iat+3600,0]],
    members:[[id,random(),sha("member:"+id+":"+auth.proof),btoa(random()),1,
      sha("browser:"+id+":"+auth.device),1,iat-60,0,"[[23]]"]],
    catalog:[],info:[],failures:[]
  };
  const bytes=JSON.stringify({id,snapshot});
  const digest=sha(bytes);
  function signGrant(fields) {
    const payload=Buffer.from(JSON.stringify({
      v:1, aud:"hours-wx-collect", owner, action:"transfer", id, digest, iat, exp:iat+90,...fields
    })).toString("base64url");
    return payload+"."+sign("sha256",Buffer.from(payload),{
      key:pair.privateKey,dsaEncoding:"ieee-p1363"
    }).toString("base64url");
  }
  let row=null, writes=0, reads=0;
  const {base,post}=await site(t,{
    read:async()=>{reads++;return structuredClone(row);},
    write:async(_,next)=>{writes++;row=structuredClone(next);return true;}
  });
  const grant=signGrant();
  const send=(body=bytes,ticket=grant,headers={})=>fetch(base+"/collect/manage/transfer",{
    method:"POST",body,headers:{"Content-Type":"application/json","X-Hours-Grant":ticket,...headers}
  });
  for (const changes of [{id:random()},{action:"create"},{iat:iat-120,exp:iat-30},{digest:sha(random())}])
    assert.equal((await send(bytes,signGrant(changes))).status,403);
  assert.equal((await send(bytes,grant,{Origin:origin})).status,403);
  assert.equal((await send(bytes+" ")).status,403);
  assert.equal((await send(bytes,signGrant({owner:sha(random())}))).status,400);
  assert.equal((await send("0".repeat(5*1024*1024+1))).status,413);
  assert.equal(reads,0);
  const response=await send();
  assert.equal(response.headers.get("x-hours-result"),"collection-v1");
  assert.equal(response.status,200);
  assert.deepEqual(await response.json(),{ok:true,id,digest});
  assert.equal(reads,2);
  assert.equal((await send()).status,200);
  assert.equal(writes,1);
  const form=await post("form");
  assert.equal(form.status,200);
  assert.deepEqual((await form.json()).values,[[23]]);
});

test("department links use duty sessions, preserve owner across renewal, and cannot write hours", async t => {
  const db=new DatabaseSync(":memory:");
  t.after(()=>db.close());
  db.exec(schemaSql);
  const {DB}=makeEnv(db);
  const sha=value=>createHash("sha256").update(value).digest("hex");
  const proof=sha(random()), owner=sha(random()), salt=random();
  const digest=sha(Buffer.concat([Buffer.from(proof,"hex"),Buffer.from(salt)]));
  const env={DB,DUTY_HOURS_ADMIN_IDS:"WM-000001",
    DUTY_HOURS_ROLE_VERIFIER_V1:JSON.stringify({salt,digest}),
    DUTY_HOURS_SIGNING_KEY_V1:pair.privateKey.export({type:"pkcs8",format:"der"}).toString("base64")};
  assert.equal((await workerApp.fetch(new Request(worker+"/v1/health"),env)).status,200);
  const call=(action,body,session)=>workerApp.fetch(new Request(worker+"/v1/hours/"+action,{
    method:"POST",headers:{"Content-Type":"application/json",...(session?{Authorization:"Hours "+session}:{})},
    body:JSON.stringify(body)
  }),env);
  async function login(owner){
    const r=await call("admin-session",{owner,proof});
    assert.equal(r.status,200);
    return (await r.json()).token;
  }
  const id=crypto.randomUUID(), field=crypto.randomUUID();
  const form={id,deadline:Math.floor(Date.now()/1000)+3000,title:"模拟登记",
    fields:[{id:field,kind:"number",label:"天数",required:true,options:[]}]};
  let saved, hoursCalls=0;
  const {base,post}=await site(t,{read(){hoursCalls++;},write(){hoursCalls++;}},{
    ready:async()=>true,read:async()=>structuredClone(saved),
    write:async record=>{saved=structuredClone(record);return true;}
  });
  async function manage(session,operation,payload={id}) {
    const body=JSON.stringify({kind:"department-tool-v1",operation,payload});
    const action=({publish:"create",list:"status",close:"close"})[operation];
    const ticket=await call("wx-grant",{action,id:id.replaceAll("-",""),digest:sha(body)},session);
    assert.equal(ticket.status,200);
    const grant=(await ticket.json()).grant;
    const r=await fetch(base+"/collect/tools/manage/"+operation,{method:"POST",body,
      headers:{"Content-Type":"application/json","X-Hours-Grant":grant}});
    assert.equal(r.headers.get("x-hours-result"),"collection-v1");
    assert.equal(r.headers.get("x-department-tools"),"v1");
    return r;
  }
  const ready=await fetch(base+"/collect/tools/ready");
  assert.deepEqual(await ready.json(),{kind:"department-tool-v1"});
  const session=await login(owner);
  const published=await manage(session,"publish",form);
  assert.equal(published.status,200);
  assert.equal((await published.json()).url,origin+"/collect/tools/"+id);
  assert.deepEqual(await (await post("tools/form",{id})).json(),form);
  const entry={id,request:crypto.randomUUID(),values:{[field]:"0"}};
  for(let i=0;i<2;i++)assert.equal((await post("tools/submit",entry)).status,200);
  const other=await login(sha(random()));
  assert.equal((await manage(other,"list")).status,404);
  assert.equal((await manage(other,"close")).status,404);
  const renewed=await login(owner);
  const snapshot=await (await manage(renewed,"list")).json();
  assert.equal(snapshot.items.length,1);
  assert.deepEqual(snapshot.items[0].values,entry.values);
  assert.equal((await (await manage(renewed,"close")).json()).closed,true);
  assert.equal((await post("tools/submit",{...entry,request:crypto.randomUUID()})).status,410);
  assert.equal(hoursCalls,0);
});
