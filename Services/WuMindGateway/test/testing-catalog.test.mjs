import { test } from "node:test";
import assert from "node:assert/strict";
import { DatabaseSync } from "node:sqlite";
import { pathToFileURL } from "node:url";
import { schemaSql, makeEnv } from "./media-fixture.mjs";
import { testingDirectory } from "../src/testing-catalog.js";
import { resolveCatalogModelForExecution, getPublicCallableModels } from "../src/model-catalog.js";

const {default:worker} = await import(process.env.TEST_WORKER_BUNDLE
  ? pathToFileURL(process.env.TEST_WORKER_BUNDLE).href : "../src/testing.js");
const origin = "https://wumind-bulling-gateway-test.wuyong9494.workers.dev";
const models = ["gpt-4o","gpt-4.1-mini","deepseek-chat","gemini-2.5-flash","gpt-image-1","kling-v3","gpt-realtime","no-price"];
function fixture(t, data = models.map(id => ({id}))) {
  const db = new DatabaseSync(":memory:");
  db.exec(schemaSql);
  const env = makeEnv(db,{OPEN_ALL_MODELS:"false",AIHUBMIX_ALLOWED_MODELS:"gpt-4o"});
  const old = globalThis.fetch;
  const requests = [];
  globalThis.fetch = async (url,opt) => {
    requests.push([String(url),opt?.method]);
    if(String(url) !== "https://aihubmix.com/v1/models" || opt?.redirect !== "manual"
      || opt.method !== "GET" || new Headers(opt.headers).get("Authorization") !== "Bearer " + env.AIHUBMIX_API_KEY) throw Error("unexpected request");
    if (!data) return new Response("",{status:403});
    return Response.json({data});
  };
  t.after(()=>{globalThis.fetch=old;db.close();});
  const call=async(path,options)=>worker.fetch(new Request(origin+path,options),env);
  return {db,env,requests,call};
}

test("Testing lists reviewed, live, priced options by capability without a paid probe",async t=>{
  const {call,requests,env,db}=fixture(t);
  const cfg=await (await call("/v1/public/config")).json();
  const items=cfg.callableModels;
  assert.deepEqual(items.map(m=>m.id).sort(),models.filter(id=>id!=="no-price").sort());
  assert.ok(!JSON.stringify(cfg).includes(env.AIHUBMIX_API_KEY));
  for(const m of items){
    assert.equal(m.probeStatus,"unverified");
    assert.equal(m.upstreamProvider,"aihubmix");
    assert.ok(m.unitPriceYuan>0 || (m.inputPricePerMillion>0 && m.outputPricePerMillion>0));
  }
  for(const cap of ["chat","text_to_image","video","realtime_voice"]){
    const list=await (await call("/v1/public/models?capability="+cap)).json();
    assert.ok(list.models.length);
    assert.deepEqual(list.models,items.filter(m=>m.capabilities.includes(cap)));
  }
  assert.ok(items.find(m=>m.id==="kling-v3").supportedParams.resolutionPricesYuan["720p"]>0);
  assert.equal(requests.length,1);
  assert.equal(db.prepare("select count(*) as n from model_catalog").get().n,0);
});
test("No bootstrap overrides on custom policy, custom hosts, failed listings or administrator rows",async t=>{
  const {db,env,requests,call}=fixture(t,null);
  const list=async()=> (await (await call("/v1/public/config")).json()).callableModels.map(m=>m.id);
  env.AIHUBMIX_ALLOWED_MODELS="deepseek-chat";
  assert.deepEqual(await list(),["deepseek-chat"]);
  env.AIHUBMIX_ALLOWED_MODELS="gpt-4o";
  env.AIHUBMIX_BASE_URL="https://example.invalid";
  assert.deepEqual(await list(),["gpt-4o"]);
  assert.equal(requests.length,0);
  delete env.AIHUBMIX_BASE_URL;
  assert.deepEqual(await list(),["gpt-4o"]);
  assert.equal(requests.length,1);
  db.prepare("INSERT INTO model_catalog(model_id,upstream_provider,display_name,enabled) VALUES(?,?,?,0)").run("gpt-4.1-mini","aihubmix","off");
  assert.deepEqual(await list(),[]);
  assert.equal(requests.length,1);
});
test("Testing selection and execution agree on price, model and capability. Unknown and disabled IDs fail closed",async t=>{
  const {env,requests}=fixture(t);
  const allow=()=>new Set(["gpt-4o"]);
  env.testingDirectory=testingDirectory(env);
  const pricing=[{id:"deepseek-chat",enabled:false}];
  const models=await getPublicCallableModels(env,pricing,allow);
  const lookup=(id,cap)=>resolveCatalogModelForExecution(env,{pricing},id,cap,allow);
  for(const m of models) for(const cap of m.capabilities){
    const actual=await lookup(m.id,cap);
    assert.equal(actual.model.id,m.id);
    assert.equal(actual.model.inputPricePerMillion,m.inputPricePerMillion);
    assert.equal(actual.model.unitPriceYuan,m.unitPriceYuan);
    assert.equal(actual.supply.provider,"aihubmix");
  }
  for(const id of ["no-price","deepseek-chat","gpt-5-mini","*"])assert.ok((await lookup(id,"chat")).error);
  assert.equal((await lookup("kling-v3","chat")).code,"capability_mismatch");
  assert.equal(requests.length,1);
});
test("Testing excludes upstream disabled or retired options and preserves explicit admin pricing",async t=>{
  const {env,call,db}=fixture(t,[{id:"gpt-5-mini",enabled:false},{id:"o3",deprecated:true},{id:"gpt-4.1"}]);
  db.prepare("INSERT OR REPLACE INTO config(key,value) VALUES('commercial_config',?)").run(JSON.stringify({pricing:[{id:"gpt-4o",provider:"openAI",displayName:"existing",enabled:true,inputPricePerMillion:8,outputPricePerMillion:16}]}));
  const cfg=await (await call("/v1/public/config")).json();
  assert.deepEqual(cfg.callableModels.map(m=>m.id),["gpt-4o","gpt-4.1"]);
  assert.equal(cfg.callableModels[0].inputPricePerMillion,8);
});
test("Current chat names require two matching sources and a flat rate. Public lookup has no credentials",async t=>{
  const {call,env}=fixture(t);
  const urls=[];
  globalThis.fetch=async(url,opt)=>{
    urls.push(url);
    const headers=new Headers(opt.headers);
    if(url.endsWith("/api/v1/models")){
      if(headers.has("Authorization"))throw Error("auth not allowed");
      return Response.json({data:["gpt-5.4-mini","deepseek-v4-flash","qwen3.8-flash"].map(model_id=>({
        model_id, retire_stage:"active", endpoints:"chat_completions", pricing:{input:1,output:2,tiers:model_id==="qwen3.8-flash"?[{}]:[]}
      }))});
    }
    return Response.json({models:[{model_id:"deepseek-v4-flash"},{id:"qwen3.8-flash"},{id:"gpt-4o"}]});
  };
  env.AIHUBMIX_ALLOWED_MODELS=" gpt-4o, ";
  const cfg=await(await call("/v1/public/config")).json();
  assert.equal(cfg.testingCatalogStatus,"listed");
  assert.deepEqual(cfg.callableModels.map(m=>m.id),["gpt-4o","deepseek-v4-flash"]);
  assert.equal(urls.length,2);
});
test("A redirect never forwards provider credentials, even to a second official-looking host",async t=>{
  const {call}=fixture(t);
  const targets=[];
  globalThis.fetch=async(url,opt)=>{
    targets.push([url,opt.redirect]);
    return Response.redirect("https://example.invalid/v1/models");
  };
  const cfg=await(await call("/v1/public/config")).json();
  assert.deepEqual(targets,[["https://aihubmix.com/v1/models","manual"]]);
  assert.equal(cfg.testingCatalogStatus,"unavailable");
  assert.deepEqual(cfg.callableModels.map(m=>m.id),["gpt-4o"]);
});
test("Dedicated media listings require active typed entries, flat reviewed unit rates and a healthy account listing",async t=>{
  const {call}=fixture(t);
  const media=[
    {model_id:"kling-v3-omni",types:"video"},{model_id:"gpt-realtime-2.1",types:"tts,stt"},
    {model_id:"kling-v3",types:"video"},{model_id:"gpt-realtime-mini",types:"tts"},
    {model_id:"unpriced",types:"video"},{model_id:"gpt-5",types:"llm"},
    {model_id:"doubao-seedance-2-5-260628",types:"video",retire_stage:"deprecated"}
  ];
  globalThis.fetch=async url=>Response.json({data:url.includes("/api/")?
      media.map(m=>({retire_stage:"active",...m})):
      [{id:"gpt-4o"},{id:"gpt-4o-mini"},{id:"kling-v3",enabled:false}]});
  const cfg=await(await call("/v1/public/config")).json();
  assert.deepEqual(cfg.callableModels.map(m=>m.id).sort(),["gpt-4o","gpt-4o-mini","gpt-realtime-2.1","kling-v3-omni"]);
  for(const m of cfg.callableModels.slice(2)){
    assert.equal(m.discoveredFrom,"testing-media-directory");
    assert.equal(m.probeStatus,"unverified");
    assert.ok(m.unitPriceYuan>0);
  }
});
