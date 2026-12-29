import {test} from "node:test";
import assert from "node:assert/strict";
import {once} from "node:events";
import {generateKeyPairSync,createHash} from "node:crypto";
import {DatabaseSync} from "node:sqlite";
import {pathToFileURL} from "node:url";
import {makeEnv,schemaSql} from "./media-fixture.mjs";
import {server} from "../cloudbase-collect/bridge.mjs";
import {processHours} from "../cloudbase-collect/storage.mjs";
const {default:worker}=await import(process.env.TEST_WORKER_BUNDLE ?
  pathToFileURL(process.env.TEST_WORKER_BUNDLE).href : "../src/testing.js");
const origin="https://wumind-bulling-gateway-test.wuyong9494.workers.dev";
const rand=()=>crypto.randomUUID().replaceAll("-","");
const sha=x=>createHash("sha256").update(x).digest("hex");
async function fixture(t){
  const sqlite=new DatabaseSync(":memory:");
  sqlite.exec(schemaSql);
  const {DB}=makeEnv(sqlite);
  const pair=generateKeyPairSync("ec",{namedCurve:"prime256v1"});
  const user="WM-000007",token=rand(),other="WM-000009",second=rand(),owner=sha("hours-wx-collect:"+user);
  const env={DB,DUTY_HOURS_ADMIN_IDS:user+","+other,
    DUTY_HOURS_SIGNING_KEY_V1:pair.privateKey.export({type:"pkcs8",format:"der"}).toString("base64")};
  for(const [who,auth] of [[user,token],[other,second]])
    sqlite.prepare("INSERT INTO users(id,token_hash,registered_role) VALUES(?,?,?)").run(who,sha(auth),"user");
  const form=rand(),state={copies:0,attempts:0};
  const store={
    async read(id){return id===state.row?.task ? structuredClone(state.row) : null;},
    async write(id,row){
      if(row.revision!==(state.row?.revision??0)+1)return false;
      if(row.revision===1) state.copies++;
      state.row=structuredClone(row);return true;
    }
  };
  const endpoint=server({store,origin:"https://example.invalid",
    issuer:pair.publicKey.export({type:"spki",format:"der"}).toString("base64")});
  endpoint.listen(0,"127.0.0.1");await once(endpoint,"listening");
  t.after(()=>{sqlite.close();endpoint.close();endpoint.closeAllConnections();});
  const local=globalThis.fetch;
  t.mock.method(globalThis,"fetch",async(url,options)=>{
    const target=new URL(url);
    assert.equal(target.pathname,"/collect/manage/transfer");
    assert.ok(target.host.endsWith(".ap-shanghai.app.tcloudbase.com"));
    assert.equal(target.protocol,"https:");
    assert.equal(options.redirect,"manual");
    assert.equal(new Headers(options.headers).has("Authorization"),false);
    if(state.block)throw Error("offline");
    const body=new TextDecoder().decode(options.body);
    assert.ok(!body.includes(user)&&!body.includes(token));
    const r=await local("http://127.0.0.1:"+endpoint.address().port+target.pathname,options);
    if(JSON.parse(body).snapshot!==null){
      state.attempts++;
      if(state.drop)throw Error("lost after insert");
      if(state.forge)return Response.json({ok:true,id:form,digest:sha("")},{headers:r.headers});
    }
    return r;
  });
  const id=form,base={id,format:2};
  const call=(action,data=base,auth=token,headers={})=>worker.fetch(new Request(origin+"/v1/hours/"+action,{
    method:"POST",headers:{"Content-Type":"application/json",...(auth?{Authorization:"Bearer "+auth}:{}),...headers},
    body:JSON.stringify(data)}),env);
  const landing=()=>worker.fetch(new Request(origin+"/hours/"+id),env);
  const members=Array.from({length:3},()=>({ref:rand(),count:1,box:btoa(rand()),proof:rand()+rand()}));
  const create={...base,months:[{key:"2026-12",days:23}],deadline:Math.floor(Date.now()/1000)+3600,members};
  assert.equal((await call("create",create)).status,200);
  const first={id,proof:members[0].proof,device:rand(),version:0,values:[[23]],confirm:false};
  assert.equal((await call("submit",first,null)).status,200);
  assert.equal((await call("enhance",{...base,catalogBox:btoa(rand()),
    members:members.map(m=>({ref:m.ref,infoBox:btoa(rand())}))})).status,200);
  const extra={id,proof:members[1].proof,device:rand(),version:0,values:[[23],[0]],addedCount:1,
    extrasBox:btoa(rand()),confirm:false};
  assert.equal((await call("submit",extra,null)).status,200);
  assert.equal((await call("return",{...base,ref:members[1].ref,version:1})).status,200);
  const before=await (await call("status")).json();
  return {state,store,call,id,owner,first,extra,members,landing,before,sqlite,second,token,base};
}
test("Testing D1 to signed Tencent import preserves each receipt and stops stale writers",async t=>{
  const f=await fixture(t);
  assert.equal((await f.call("relocate",f.base,null)).status,401);
  assert.equal((await f.call("relocate",f.base,f.second)).status,404);
  assert.equal((await f.call("relocate",f.base,f.token,{Origin:origin})).status,403);
  assert.equal((await f.call("relocate",{...f.base,snapshot:{}})).status,400);
  assert.equal((await f.call("wx-grant",{action:"transfer",id:f.id,digest:sha("")})).status,400);
  assert.equal(f.state.copies,0);
  const result=await f.call("relocate");
  assert.equal(result.status,200);
  assert.deepEqual(await result.json(),{id:f.id,migrated:true});
  const current=await processHours(f.store,"status",f.base,f.owner);
  assert.deepEqual(await current.json(),f.before);
  for (const cmd of ["status","delete","close","extend","return","enhance"])
    assert.equal((await f.call(cmd)).status,409);
  assert.equal((await f.call("submit",f.first,null)).status,409);
  assert.match(await (await f.landing()).text(),/已迁至腾讯云/);
  for(const sql of ["UPDATE duty_hours_members SET device=NULL","UPDATE duty_hours_tasks SET signature=NULL",
    "UPDATE duty_hours_tasks SET deadline=deadline+60"])
    assert.throws(()=>f.sqlite.exec(sql),/hours transfer/);
  assert.equal((await processHours(f.store,"form",{...f.first,device:rand()})).status,423);
  assert.equal((await processHours(f.store,"submit",{...f.extra,version:2,device:rand()})).status,200);
  assert.equal((await f.call("relocate")).status,200);
  assert.equal(f.state.copies,1);
  assert.equal(f.state.attempts,1);
  const after=await (await processHours(f.store,"status",f.base,f.owner)).json();
  assert.equal(after.members.find(x=>x.ref===f.members[1].ref).version,3);
});
test("receiver offline before lock, then lost receipt, tampered digest and concurrent recovery",async t=>{
  const f=await fixture(t);
  f.state.block=true;
  assert.equal((await f.call("relocate")).status,503);
  assert.equal((await f.call("status")).status,200);
  f.state.block=false;f.state.drop=true;
  assert.equal((await f.call("relocate")).status,503);
  assert.equal(f.state.copies,1);
  assert.equal((await f.call("submit",f.extra,null)).status,409);
  assert.match(await (await f.landing()).text(),/正在核对/);
  f.state.drop=false;f.state.forge=true;
  assert.equal((await f.call("relocate")).status,503);
  f.state.forge=false;
  const results=await Promise.all([f.call("relocate"),f.call("relocate")]);
  assert.deepEqual(results.map(r=>r.status),[200,200]);
  assert.equal(f.state.copies,1);
  assert.deepEqual(await (await processHours(f.store,"status",f.base,f.owner)).json(),f.before);
});
