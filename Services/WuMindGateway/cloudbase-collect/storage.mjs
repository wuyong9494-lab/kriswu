// One CloudBase test task per row. SQLite is a per-request validation engine,
// never the durable store. Only an acknowledged compare-and-swap is a receipt.
import { DatabaseSync } from "node:sqlite";
import { handleDutyHours } from "../src/duty-hours.js";

const id = s => typeof s === "string" && /^[a-f0-9]{32}$/.test(s);
const hash = s => typeof s === "string" && /^[a-f0-9]{64}$/.test(s);
const cutoff = () => Math.floor(Date.now()/1000) - 30*86400;
const requireValid = ok => { if (!ok) throw new Error("Invalid collection state"); };
const error = (status,message) => Response.json({error:message},{
  status,headers:{"Cache-Control":"private, no-store","X-Content-Type-Options":"nosniff","Referrer-Policy":"no-referrer"}
});

function checkRow(task,row) {
  requireValid(id(task) && row.task === task && hash(row.owner) &&
    Number.isInteger(row.revision) && row.revision > 0 && row.revision <= 2147483647 &&
    Number.isSafeInteger(row.deadline) && typeof row.tombstone === "boolean" &&
    row.snapshot?.tasks?.length === 1);
  const [key,owner,signature,months,deadline,closed] = row.snapshot.tasks[0];
  requireValid(key === task && owner === row.owner && deadline === row.deadline &&
    (closed === 0 || closed === 1) && (row.tombstone
      ? signature === null && !!closed && months === "[]" && !row.snapshot.members.length &&
        !row.snapshot.info.length && !row.snapshot.catalog.length && !row.snapshot.failures.length
      : hash(signature) && row.snapshot.members.length > 0));
}

export function cloudStorage({envId,apiKey,fetchImpl=fetch}) {
  requireValid(typeof envId === "string" && /^[a-z0-9][a-z0-9-]{2,62}$/.test(envId)
    && typeof apiKey === "string" && apiKey.trim());
  const base = "https://"+envId+".api.tcloudbasegateway.com/v1/rdb/rest/hours_wx_collect";
  async function request(method,query,body) {
    try {
      const headers = { Authorization:"Bearer "+apiKey, Accept:"application/json" };
      if (body) {
        headers["Content-Type"]="application/json";
        headers.Prefer="return=representation";
      }
      const res=await fetchImpl(base+"?"+new URLSearchParams(query),{
        method,headers,body:JSON.stringify(body),redirect:"error",cache:"no-store",
        signal:AbortSignal.timeout(4800)
      });
      if (body && res.status===409) return null;
      requireValid(res.ok);
      const rows=await res.json();
      requireValid(Array.isArray(rows) && (rows.length===0 || (rows.length===1 && rows[0])));
      return rows[0] ?? null;
    } catch {
      throw new Error("Collection storage unavailable");
    }
  }
  return {
    async read(task) {
      requireValid(id(task));
      const row=await request("GET",{task:"eq."+task,deadline:"gt."+cutoff(),
        select:"task,owner,revision,deadline,tombstone,snapshot"});
      if (row) checkRow(task,row);
      return row;
    },
    async write(task,row) {
      checkRow(task,row);
      const {owner,revision,deadline,tombstone,snapshot}=row;
      const values={revision,deadline,tombstone,snapshot};
      const saved=revision===1
        ? await request("POST",{select:"revision"},{task,owner,...values})
        : await request("PATCH",{task:"eq."+task,owner:"eq."+owner,
            revision:"eq."+(revision-1),tombstone:"eq.false",deadline:"gt."+cutoff(),
            select:"revision"},values);
      if (!saved) return false;
      requireValid(saved.revision===revision);
      return true;
    }
  };
}

function adapter(db) {
  return {
    prepare(sql) {
      const stmt=db.prepare(sql);
      let args=[];
      return {
        bind(...bindings){args=bindings;return this;},
        first(){return stmt.get(...args) ?? null;},
        all(){return {results:stmt.all(...args)};},
        run(){return {meta:{changes:stmt.run(...args).changes}};}
      };
    },
    batch(statements) {
      db.exec("BEGIN");
      try {
        const result=statements.map(s=>s.run());
        db.exec("COMMIT");
        return result;
      } catch (e) {db.exec("ROLLBACK");throw e;}
    }
  };
}

// Positional rows are read/written exclusively using this schema. Never run SQL,
// supply identifiers or deserialize an SQLite database received from the cloud.
const tables = {
  tasks: [1,"id PRIMARY KEY,owner,signature,months,deadline,closed DEFAULT 0"],
  members: [200,"task,ref,verifier,box,lines,device,version DEFAULT 0,submitted DEFAULT 0,returned DEFAULT 0,entries,PRIMARY KEY(task,ref),UNIQUE(task,verifier)"],
  catalog: [1,"task PRIMARY KEY,box,nonce"],
  info: [200,"task,ref,box,PRIMARY KEY(task,ref)"],
  failures: [64,"bucket PRIMARY KEY,hits,expires"]
};

function restore(db,task,row) {
  if (row) checkRow(task,row);
  for (const [name,[limit,schema]] of Object.entries(tables)) {
    const table="duty_hours_"+name;
    db.exec("CREATE TABLE "+table+" ("+schema+")");
    if (!row) continue;
    const rows=row.snapshot[name];
    requireValid(Array.isArray(rows) && rows.length <= limit);
    const count=db.prepare("PRAGMA table_info("+table+")").all().length;
    const insert=db.prepare("INSERT INTO "+table+" VALUES ("+Array(count).fill("?").join(",")+")");
    for (const values of rows) {
      requireValid(Array.isArray(values) && values.length===count &&
        (name==="failures" ? hash(values[0]) : values[0]===task));
      insert.run(...values);
    }
  }
}

function capture(db,revision) {
  const snapshot={};
  for (const name of Object.keys(tables)) {
    const stmt=db.prepare("SELECT * FROM duty_hours_"+name);
    stmt.setReturnArrays(true);
    snapshot[name]=stmt.all();
  }
  const [task,owner,signature,,deadline]=snapshot.tasks[0];
  const tombstone=signature===null;
  if (tombstone) {
    // No personal data, submissions or rate-limit buckets survive deletion.
    for (const name of ["members","catalog","info","failures"]) snapshot[name]=[];
  }
  const row={task,owner,revision,deadline,tombstone,snapshot};
  checkRow(task,row);
  return row;
}

const admin = new Set(["create","enhance","status","close","return","delete","extend"]);
const staff = new Set(["form","submit"]);
export async function processHours(store,action,body,owner=null) {
  if (!admin.has(action) && !staff.has(action)) return error(404,"未找到填报服务。");
  if (admin.has(action) ? !hash(owner) : owner!==null) return error(403,"没有操作权限。");
  if (!id(body?.id) || (action==="close" && (!body.versions || !Number.isSafeInteger(body.deadline))))
    return error(400,"请核对任务及提交版本。");
  let db;
  try {
    const task=body.id;
    const row=await store.read(task);
    if (row) checkRow(task,row);
    const current=row && row.deadline>cutoff() ? row : null;
    if (!current && staff.has(action)) return error(410,"本次填报已结束，请联系发起人。");
    if (current && owner && owner!==current.owner) return error(404,"未找到该任务，请确认发起账号。");
    db=new DatabaseSync(":memory:");
    restore(db,task,current);
    const origin="https://hours.invalid";
    const headers={"Content-Type":"application/json",Origin:origin};
    if (hash(store.network)) headers["CF-Connecting-IP"]=store.network;
    const changes=()=>db.prepare("SELECT total_changes() AS n").get().n;
    const before=changes();
    const response=await handleDutyHours(new Request(origin+"/v1/hours/"+action,{
      method:"POST",headers,body:JSON.stringify(body)
    }),{DB:adapter(db)},owner);
    // Failed identity checks also update their five-minute throttling buckets.
    if ((!response.ok && !(staff.has(action) && response.status===403)) ||
        before===changes() || current?.tombstone) return response;
    db.exec("DELETE FROM duty_hours_failures WHERE expires <= unixepoch()");
    const saved=await store.write(task,capture(db,(current?.revision ?? 0)+1));
    if (!saved) return error(409,action==="create"
      ? "任务已变化或数量已达上限，请刷新后核对。"
      : "填报内容已变化，请重新核对最新状态。");
    return response;
  } catch {
    return error(503,"填报服务暂时不可用。若已提交，请先核对回执。");
  } finally { db?.close(); }
}
