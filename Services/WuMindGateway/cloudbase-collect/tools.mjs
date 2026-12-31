// Independent, versioned test forms. A public link can submit but cannot
// enumerate responses. Only the owner of a grant over the exact body can read.
import {isDeepStrictEqual as same} from "node:util";
import {toolPage} from "./tools-page.mjs";
import {deadlineLimit} from "./storage.mjs";

const kind="department-tool-v1", prefix="/collect/tools/";
const id=s=>typeof s==="string" && /^[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}$/.test(s);
const object=v=>v!==null && typeof v==="object" && !Array.isArray(v);
const keys=(v,...names)=>object(v) && same(Object.keys(v).sort(), names.sort());
const validText=(v,n)=>typeof v==="string" && v.length>0 && v.length<=n &&
  v.trim()===v && !/[\p{Cc}\p{Cf}\p{Cs}\uFFFE\uFFFF]/u.test(v);
const unique=values=>new Set(values.map(v=>v.normalize())).size===values.length;
const clock=()=>Math.floor(Date.now()/1000);
function schema(v) {
  if (!keys(v,"id","title","fields","deadline") || !id(v.id) || !validText(v.title,80) ||
      !Number.isSafeInteger(v.deadline) || v.deadline>=deadlineLimit ||
      !Array.isArray(v.fields) || !v.fields.length || v.fields.length>20) return false;
  return v.fields.every(f=>keys(f,"id","kind","label","required","options") &&
    id(f.id) && validText(f.label,60) && typeof f.required==="boolean" &&
    Array.isArray(f.options) && (f.kind==="choice"
      ? f.options.length>=2 && f.options.length<=30 && f.options.every(o=>validText(o,60)) && unique(f.options)
      : ["date","number","text"].includes(f.kind) && !f.options.length)) &&
    v.fields.some(f=>f.required) && unique(v.fields.map(f=>f.id)) && unique(v.fields.map(f=>f.label));
}
function checked(form,values) {
  if (!object(values) || Object.keys(values).some(k=>!form.fields.some(f=>f.id===k))) return null;
  const result={}, dates=new Map();
  for (const f of form.fields) {
    const value=values[f.id]===undefined ? "" : values[f.id];
    if (!f.required && value==="") { result[f.id]=""; continue; }
    if (!validText(value,500)) return null;
    if (f.kind==="date") {
      if (!/^(19|20|21)\d\d-\d\d-\d\d$/.test(value) || Number.isNaN(Date.parse(value)) ||
          new Date(value).toISOString().slice(0,10)!==value) return null;
      dates.set(f.label,value);
    }
    if (f.kind==="number" && !/^(0|[1-9][0-9]{0,5})(\.\d{1,2})?$/.test(value)) return null;
    if (f.kind==="choice" && !f.options.includes(value)) return null;
    result[f.id]=value;
  }
  for(const [a,b] of [["开始日期","结束日期"],["借用日期","归还日期"]])
    if (dates.has(a)&&dates.has(b)&&dates.get(a)>dates.get(b)) return null;
  return result;
}

const headers={"X-Hours-Result":"collection-v1","X-Department-Tools":"v1","Cache-Control":"private, no-store",
  "Referrer-Policy":"no-referrer","X-Content-Type-Options":"nosniff","X-Frame-Options":"DENY","X-Robots-Tag":"noindex"};
const reply=(body,status=200)=>Response.json(body,{status,headers});
const failure=status=>reply({error:status},status);
export async function toolsRoute(req,origin,store,grant,readBody) {
  if (!store) return failure(503);
  const path=req.url.slice(prefix.length).split("?")[0];
  if (["GET","HEAD"].includes(req.method)) {
    if (path==="ready") return await store.ready() ? reply({kind}) : failure(503);
    if (id(path)) return toolPage(headers);
    return failure(404);
  }
  const match=/^manage\/(publish|list|close)$/.exec(path);
  if (req.method!=="POST" || (!match && !["form","submit"].includes(path))) return failure(404);
  const ticket=req.headers["x-hours-grant"];
  if (req.headers.authorization || (match ? req.headers.origin || !ticket : req.headers.origin!==origin || ticket))
    return failure(403);
  if (req.headers["content-type"]?.split(";")[0].trim().toLowerCase()!=="application/json") return failure(415);
  const op=match?.[1] ?? path;
  let bytes,body,owner;
  try {
    bytes=await readBody(req,op==="publish"?262144:op==="submit"?65536:1024);
    body=JSON.parse(new TextDecoder("utf-8",{fatal:true}).decode(bytes));
  } catch(e){return failure(e instanceof RangeError?413:400);}
  if (match) {
    if (!keys(body,"kind","operation","payload") || body.operation!==op || body.kind!==kind) return failure(400);
    body=body.payload;
    if (!id(body?.id)) return failure(400);
    owner=grant(ticket,({publish:"create",list:"status",close:"close"})[op],body.id.replaceAll("-",""),bytes)?.owner;
    if (!owner) return failure(403);
  }
  const task=body?.id;
  if (!id(task) || !(op==="publish" ? schema(body) : op==="submit"
    ? keys(body,"id","request","values") && id(body.request) : keys(body,"id"))) return failure(400);
  for (let attempt=0;attempt<4;attempt++) {
    const row=await store.read(task), now=clock();
    if (row && owner && row.owner!==owner) return failure(404);
    if (row && (row.task!==task || row.snapshot?.form?.id!==task || row.deadline!==row.snapshot.form.deadline ||
        !schema(row.snapshot.form) || typeof row.snapshot.closed!=="boolean" ||
        !Array.isArray(row.snapshot.items) || !Number.isSafeInteger(row.revision))) return failure(503);
    if (op==="publish") {
      if (body.deadline<=now || body.deadline>now+90*86400) return failure(400);
      if (row && (row.snapshot.closed || !same(row.snapshot.form,body))) return failure(409);
      if (!row && !await store.write({task,owner,revision:1,deadline:body.deadline,
          snapshot:{form:body,items:[],closed:false}})) continue;
      return reply({id:task,url:origin+prefix+task});
    }
    if (!row || row.deadline<=now-30*86400) return failure(404);
    const {form,items,closed}=row.snapshot;
    const ended=closed || now>=row.deadline;
    const commit=snapshot=>store.write({...row,snapshot,revision:row.revision+1});
    if (match) {
      if (op==="close" && !ended && !await commit({...row.snapshot,closed:true})) continue;
      return reply({id:task,closed:ended||op==="close",items});
    }
    if (op==="form") return ended ? failure(410) : reply(form);
    const values=checked(form,body.values);
    if (!values) return failure(400);
    const prior=items.find(x=>x.id===body.request);
    if (prior) return same(prior.values,values) ? reply({received:true}) : failure(409);
    if (ended) return failure(410);
    if (items.length>=200) return failure(413);
    const next={...row.snapshot,items:[...items,{id:body.request,values,createdAt:now}]};
    if (await commit(next)) return reply({received:true});
  }
  return failure(409);
}

// Dedicated table, never fall back to the hours collection or publish to another origin.
export function cloudTools({envId,apiKey,fetchImpl=fetch}) {
  if (!/^[a-z0-9][a-z0-9-]{2,62}$/.test(envId) || !apiKey) throw Error("Missing test setup");
  const base="https://"+envId+".api.tcloudbasegateway.com/v1/rdb/rest/department_tools_v1?";
  async function request(method,query,body) {
    const res=await fetchImpl(base+new URLSearchParams(query),{method,redirect:"error",cache:"no-store",
      signal:AbortSignal.timeout(4800),headers:{Authorization:"Bearer "+apiKey,Accept:"application/json",
        "Content-Type":"application/json",Prefer:"return=representation"},body:JSON.stringify(body)});
    if(body && res.status===409) return null;
    if(!res.ok) throw Error("Tool storage unavailable");
    const rows=await res.json();
    if(!Array.isArray(rows)||rows.length>1) throw Error("Invalid tools response");
    return rows[0]??null;
  }
  return {
    async ready(){await request("GET",{select:"task",limit:0});return true;},
    async read(task){return request("GET",{task:"eq."+task,deadline:"gt."+(clock()-30*86400),
      select:"task,owner,deadline,revision,snapshot"});},
    async write(row){
      const {task,owner,revision,snapshot}=row;
      const result=revision===1 ? await request("POST",{select:"task,revision"},row) :
        await request("PATCH",{select:"task,revision",task:"eq."+task,owner:"eq."+owner,
          revision:"eq."+(revision-1)},{revision,snapshot});
      return result?.task===task && result.revision===revision;
    }
  };
}
