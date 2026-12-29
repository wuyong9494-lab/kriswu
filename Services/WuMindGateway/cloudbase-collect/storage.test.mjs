import test from "node:test";
import assert from "node:assert/strict";
import {randomBytes} from "node:crypto";
import {readFileSync} from "node:fs";
import {createRequire} from "node:module";
import {cloudStorage,processHours} from "./storage.mjs";

const hex = n => randomBytes(n).toString("hex");
const now = () => Math.floor(Date.now()/1000);
function fixture() {
  const rows=new Map(), writes=[];
  const store={
    read(task){return structuredClone(rows.get(task)) ?? null;},
    write(task,row) {
      writes.push(row.revision);
      if ((rows.get(task)?.revision ?? 0)!==row.revision-1) return false;
      rows.set(task,structuredClone(row));
      return true;
    }
  };
  const id=hex(16), owner=hex(32), device=hex(16);
  const person={proof:hex(32),ref:hex(16),count:1,box:"X".repeat(44),infoBox:"Y".repeat(44)};
  const create={members:[person],months:[{key:"2026-11",days:21}],deadline:now()+30000};
  const auth={proof:person.proof,device};
  const submit={...auth,version:0,values:[[21]],confirm:false};
  const api=(action,body={},role=owner)=>processHours(store,action,{id,format:2,...body},role);
  return {rows,writes,store,api,id,owner,auth,create,person,submit};
}

test("unknown tasks, untrusted operations and unauthorized owners cannot persist anything",async()=>{
  const {api,auth,submit,create,rows,writes}=fixture();
  for (const action of ["create","enhance","status","close","return","extend","delete"]) {
    for (const actor of [null,"WM-000001","f".repeat(63),1]) assert.equal((await api(action,create,actor)).status,403);
  }
  assert.equal((await api("form",auth,null)).status,410);
  assert.equal((await api("submit",submit,null)).status,410);
  assert.equal((await api("form",auth)).status,403);
  assert.equal((await api("invalid")).status,404);
  assert.equal((await api("create",{...create,id:"../"})).status,400);
  assert.equal(rows.size,0);
  assert.deepEqual(writes,[]);
  assert.equal((await api("create",create)).status,200);
  for (const action of ["status","create","return","extend","delete"]) {
    assert.equal((await api(action,create,hex(32))).status,404);
  }
  assert.deepEqual(writes,[1]);
});

test("task restoration reuses all checks, avoids read writes and drops raw credentials",async()=>{
  const {api,auth,submit,create,person,writes,rows,id}=fixture();
  person.name="虚构职员";
  const rawAccount="WM-000001";
  assert.equal((await api("create",{...create,rawAccount})).status,200);
  assert.equal((await api("create",create)).status,200);
  assert.equal((await api("status")).status,200);
  assert.equal((await api("form",auth,null)).status,200);
  assert.equal((await api("submit",{...submit,values:[[20]]},null)).status,422);
  assert.deepEqual(writes,[1]);
  assert.equal((await api("enhance",{members:[person],catalogBox:"Z".repeat(64)})).status,200);
  assert.equal((await api("submit",submit,null)).status,409);
  const complete={...submit,addedCount:1,extrasBox:"B".repeat(64),values:[[14],[7]]};
  assert.equal((await api("submit",complete,null)).status,200);
  assert.equal((await api("submit",complete,null)).status,409);
  assert.equal((await api("form",{...auth,device:hex(16)},null)).status,423);
  const report=await (await api("status")).json();
  assert.deepEqual(report.members[0].values,complete.values);
  assert.equal(report.members[0].version,1);
  const encoded=JSON.stringify(rows.get(id));
  for(const text of [auth.device,auth.proof,person.name,rawAccount]) assert.ok(!encoded.includes(text));
  assert.deepEqual(writes,[1,2,3]);
  assert.equal((await api("return",{ref:person.ref,version:2})).status,409);
  assert.equal((await api("return",{ref:person.ref,version:1})).status,200);
  const second={...auth,device:hex(16)};
  const returned=await (await api("form",second,null)).json();
  assert.equal(returned.values,null);
  assert.equal(returned.version,2);
  assert.equal(returned.returned,true);
  assert.equal((await api("submit",{...complete,...second,version:2},null)).status,200);
  const deadline=create.deadline+60;
  assert.equal((await api("extend",{deadline})).status,200);
  assert.equal((await api("close",{})).status,400);
  assert.equal((await api("close",{deadline,versions:{[person.ref]:1}})).status,409);
  assert.equal((await api("close",{deadline:deadline-60,versions:{[person.ref]:3}})).status,409);
  assert.equal((await api("close",{deadline,versions:{[person.ref]:3}})).status,200);
  assert.equal((await api("form",second,null)).status,410);
  assert.equal((await api("delete")).status,200);
  const tombstone=rows.get(id);
  assert.equal(tombstone.tombstone,true);
  for(const name of ["members","info","catalog","failures"]) assert.deepEqual(tombstone.snapshot[name],[]);
  assert.equal((await api("create",create)).status,409);
  assert.equal((await api("status")).status,404);
  assert.equal((await api("form",auth,null)).status,410);
  assert.deepEqual(rows.get(id),tombstone);
});

test("invalid proofs increment only scoped failure buckets; throttled requests do not mutate",async()=>{
  const {store,api,id,rows,auth,submit,create,writes}=fixture();
  await api("create",create);
  store.network=hex(32);
  const attempts={...submit,proof:hex(32)};
  for (let i=0;i<15;i++) assert.equal((await api("submit",attempts,null)).status,403);
  assert.equal((await api("form",auth,null)).status,429);
  assert.equal((await api("submit",submit,null)).status,429);
  const state=rows.get(id).snapshot;
  assert.equal(state.failures.length,2);
  assert.ok(!JSON.stringify(state).includes(attempts.proof));
  store.network=hex(32);
  const status=await (await api("form",auth,null)).json();
  assert.equal(status.version,0);
  assert.equal(status.values,null);
  assert.equal(writes.length,16);
});

test("optimistic writes never overwrite each other or replay an ambiguous acknowledgement",async()=>{
  const {api,store,rows,id,writes,submit,create}=fixture();
  await api("create",create);
  const results=await Promise.all([api("submit",submit,null),api("submit",submit,null)]);
  assert.deepEqual(results.map(r=>r.status).sort(),[200,409]);
  assert.equal(rows.get(id).revision,2);
  assert.deepEqual(writes,[1,2,2]);
  const save=store.write;
  store.write=(key,row)=>{save(key,row);throw Error("sensitive");};
  const lost=await api("submit",{...submit,version:1},null);
  assert.equal(lost.status,503);
  assert.ok(!(await lost.text()).includes("sensitive"));
  assert.equal((await (await api("status")).json()).members[0].version,2);
  assert.deepEqual(writes,[1,2,2,3]);
});

test("restore rejects cross-task snapshots and malformed transient rows",async()=>{
  const {api,id,rows,create,auth,writes}=fixture();
  await api("create",create);
  const other=hex(16);
  rows.set(other,rows.get(id));
  assert.equal((await api("form",{...auth,id:other},null)).status,503);
  const member=rows.get(id).snapshot.members[0];
  member[0]=other;
  assert.equal((await api("form",auth,null)).status,503);
  member[0]=id;
  member.push("invalid");
  assert.equal((await api("form",auth,null)).status,503);
  assert.deepEqual(writes,[1]);
});

test("PostgREST checks revision, ownership and expiry, filters output and rejects ambiguous replies",async()=>{
  const {api,rows,id,owner,create}=fixture();
  await api("create",create);
  const row=rows.get(id);
  const calls=[],opts={envId:"local-test",apiKey:hex(20)};
  const replies=[[row],[{revision:1}],409,[],[{revision:2}],[{revision:7}],[row,row],503];
  const db=cloudStorage({...opts,fetchImpl:async(url,request)=>{
    const uri=new URL(url);
    assert.equal(uri.origin+uri.pathname,"https://local-test.api.tcloudbasegateway.com/v1/rdb/rest/hours_wx_collect");
    assert.equal(request.headers.Authorization,"Bearer "+opts.apiKey);
    assert.equal(request.redirect,"error");
    if(request.body) assert.equal(request.headers.Prefer,"return=representation");
    calls.push([request.method,Object.fromEntries(uri.searchParams),request.body && JSON.parse(request.body)]);
    const result=replies.shift();
    return Array.isArray(result)?Response.json(result):new Response(null,{status:result});
  }});
  assert.throws(()=>cloudStorage({...opts,envId:"elsewhere.local"}));
  assert.throws(()=>cloudStorage({...opts,apiKey:""}));
  await assert.rejects(db.read("../"));
  await assert.rejects(db.write(hex(16),row));
  assert.equal(calls.length,0);
  assert.deepEqual(await db.read(id),row);
  assert.equal(await db.write(id,row),true);
  assert.equal(await db.write(id,row),false);
  const update={...row,revision:2};
  assert.equal(await db.write(id,update),false);
  assert.equal(await db.write(id,update),true);
  await assert.rejects(db.write(id,update));
  await assert.rejects(db.read(id));
  await assert.rejects(db.read(id));
  assert.equal(calls[0][1].task,"eq."+id);
  assert.match(calls[0][1].deadline,/^gt\.[0-9]+$/);
  assert.equal(calls[1][0],"POST");
  assert.equal(calls[3][0],"PATCH");
  assert.deepEqual(calls[3][1],{task:"eq."+id,owner:"eq."+owner,revision:"eq.1",
    deadline:calls[3][1].deadline,tombstone:"eq.false",select:"revision"});
  assert.equal(calls[3][2].revision,2);
  assert.equal("owner" in calls[3][2],false);
  assert.equal(calls.length,8);
});

const require=createRequire(import.meta.url);
let PGlite;
try { ({PGlite}=require("@electric-sql/pglite")); } catch (e) { if (e.code!=="MODULE_NOT_FOUND") throw e; }
test("isolated PostgreSQL enforces role grants, immutable deletion, quota and physical expiry",
  {skip:!PGlite && "Optional PGlite not installed"}, async t=>{
  const db=new PGlite();
  t.after(()=>db.close());
  await db.exec("CREATE ROLE anon; CREATE ROLE authenticated; CREATE ROLE service_role;");
  await db.exec(readFileSync(new URL("./schema.sql",import.meta.url),"utf8"));
  for (const role of ["anon","authenticated"]) {
    await db.exec("SET ROLE "+role);
    await assert.rejects(db.query("SELECT * FROM hours_wx_collect"),{code:"42501"});
    await assert.rejects(db.query("DELETE FROM hours_wx_collect"),{code:"42501"});
    await db.exec("RESET ROLE");
  }
  await db.exec("SET ROLE service_role");
  const owner=hex(32), first=hex(16);
  const add=(id,who=owner)=>db.query("INSERT INTO hours_wx_collect VALUES ($1,$2,1,$3,false,'{}') RETURNING revision",
    [id,who,now()+600]);
  await add(first);
  await assert.rejects(db.query("DELETE FROM hours_wx_collect"),{code:"42501"});
  await assert.rejects(db.query("UPDATE hours_wx_collect SET owner=$1",[hex(32)]),{code:"42501"});
  await assert.rejects(db.query("UPDATE hours_wx_collect SET revision=3"),{code:"23505"});
  for(let i=1;i<24;i++) await add(hex(16));
  await assert.rejects(add(hex(16)),{code:"23505"});
  await add(hex(16),hex(32));
  await db.query("UPDATE hours_wx_collect SET revision=2,tombstone=true WHERE task=$1",[first]);
  await assert.rejects(db.query("UPDATE hours_wx_collect SET revision=3,tombstone=false WHERE task=$1",[first]),{code:"23505"});
  await add(hex(16));
  await db.exec("RESET ROLE; ALTER TABLE hours_wx_collect DISABLE TRIGGER hours_wx_collect_before_write");
  await db.query("UPDATE hours_wx_collect SET deadline=$1 WHERE task=$2 OR owner<>$3",[now()-2592100,first,owner]);
  await db.exec("ALTER TABLE hours_wx_collect ENABLE TRIGGER hours_wx_collect_before_write; SET ROLE service_role");
  await add(hex(16),hex(32));
  assert.equal((await db.query("SELECT count(*)::int AS n FROM hours_wx_collect")).rows[0].n,25);
});
