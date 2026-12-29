// Imported exclusively by the Testing Worker. The only recipient is the existing
// Shanghai test function. A phone cannot sign, upload or choose a snapshot.
import { hasSchema } from "./duty-hours.js";
const target = "https://causal-kiwi-d1gnar819bb5e9a9b-1302433079.ap-shanghai.app.tcloudbase.com/collect/manage/transfer";
const limit = 1811520000;
const cap = 5 * 1024 * 1024;
const live = "signature IS NOT NULL AND deadline>unixepoch()-2592000";
const utf8 = new TextEncoder();
const validID = key => typeof key === "string" && /^[0-9a-f]{32}$/.test(key);
const setup = new WeakSet();
const message = phase => phase === "done"
  ? "已迁至腾讯云。已提交无需重填，未提交请用群内最新链接或二维码。如需修改请联系收表人。"
  : "正在核对腾讯云收表数据，已交记录保留。请稍后从群里的新链接打开。";
function requireState(value) {
  if (!value) throw new Error("Incomplete transfer");
}
async function exists(db, table) {
  return !!await db.prepare("SELECT 1 FROM sqlite_master WHERE type='table' AND name=?").bind(table).first();
}

// The fence and triggers live in D1, not in the lifetime of a single isolate.
// They also cover a submission or organizer write already past its HTTP checks.
// Do not delete the original. The ordinary retention job still cascades deletes.
async function ensureTransfer(db) {
  if (setup.has(db)) return;
  const statements = [db.prepare(`CREATE TABLE IF NOT EXISTS duty_hours_transfer (
    task TEXT PRIMARY KEY REFERENCES duty_hours_tasks(id) ON DELETE CASCADE,
    state TEXT NOT NULL CHECK(state IN ('pending','done')), digest TEXT)`)];
  for (const [name,event,table,column] of [
    ["task","UPDATE","tasks","OLD.id"],["member","UPDATE","members","OLD.task"],
    ["roster","INSERT","members","NEW.task"],["catalog","INSERT","catalog","NEW.task"],
    ["info","INSERT","info","NEW.task"]
  ]) {
    statements.push(db.prepare(`CREATE TRIGGER IF NOT EXISTS hours_fence_${name}
      BEFORE ${event} ON duty_hours_${table}
      WHEN EXISTS (SELECT 1 FROM duty_hours_transfer WHERE task=${column})
      BEGIN SELECT RAISE(ABORT,'hours transfer'); END`));
  }
  await db.batch(statements);
  setup.add(db);
}

export async function transferNotice(db,id,owner) {
  if (!validID(id) || (!setup.has(db) && !await exists(db,"duty_hours_transfer"))) return null;
  const match = await db.prepare(`SELECT f.state FROM duty_hours_transfer f
    JOIN duty_hours_tasks t ON t.id=f.task WHERE f.task=? AND (? IS NULL OR t.owner=?)`)
    .bind(id,owner,owner).first();
  return match ? message(match.state) : null;
}

export function movedPage(notice,head) {
  return new Response(head ? null : `<!doctype html><html lang="zh-CN"><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1"><title>工时填报</title>
<style>:root{color-scheme:light dark}body{max-width:28em;margin:16vh auto;padding:0 1.5em;font:17px/1.75 system-ui}h1{font-size:24px}</style>
<h1>工时填报</h1><p>${notice}</p></html>`,{headers:{"Cache-Control":"private, no-store",
    "Content-Type":"text/html; charset=utf-8","Referrer-Policy":"no-referrer",
    "Content-Security-Policy":"default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; frame-ancestors 'none'",
    "X-Content-Type-Options":"nosniff"}});
}

// The serialized fields have a fixed order so an interrupted request always
// has the same identity. Never send the source owner ID or the invitation secret.
async function snapshot(db,task,owner) {
  const {id,signature,months,deadline,closed}=task;
  const rows=async (sql,cols) => (await db.prepare(sql).bind(id).all()).results.map(r=>cols.map(c=>r[c]));
  const members=await rows("SELECT * FROM duty_hours_members WHERE task=? ORDER BY ref",
    ["task","ref","verifier","box","lines","device","version","submitted","returned","entries"]);
  const catalog=await rows("SELECT task,box,nonce FROM duty_hours_catalog WHERE task=?",["task","box","nonce"]);
  const info=await rows("SELECT task,ref,box FROM duty_hours_info WHERE task=? ORDER BY ref",["task","ref","box"]);
  requireState(members.length>0 && info.length===(catalog.length?members.length:0));
  return {tasks:[[id,owner,signature,months,deadline,closed]],members,catalog,info,failures:[]};
}

async function deliver(id,bytes,sign) {
  const {grant,digest}=await sign(id,bytes);
  const response=await fetch(target,{method:"POST",body:bytes,redirect:"manual",signal:AbortSignal.timeout(18000),
    headers:{"Content-Type":"application/json","X-Hours-Grant":grant,"Cache-Control":"no-store"}});
  if (response.status>=300 && response.status<400 ||
      response.headers.get("X-Hours-Result")!=="collection-v1") throw new Error("HTTP "+response.status);
  return {response,digest};
}

// Authenticate the destination before freezing any entries. The intentionally
// empty probe is rejected by the signed transfer validator without a DB write.
export async function checkReceiver(sign) {
  const id=crypto.randomUUID().replaceAll("-","");
  const {response}=await deliver(id,utf8.encode(JSON.stringify({id,snapshot:null})),sign);
  await response.arrayBuffer();
  requireState(response.status===400);
}

export async function relocate(db,user,id,owner,sign) {
  const missing = {status:404,error:"没有可迁移的原任务，请核对创建账号和在线保留期限。"};
  if (!validID(id)) return {status:400,error:"请重新选择工时任务。"};
  if (!await hasSchema(db)) return missing;
  const original=await db.prepare(`SELECT deadline FROM duty_hours_tasks WHERE id=? AND owner=? AND ${live}`)
    .bind(id,user).first();
  if (!original) return missing;
  if (original.deadline>=limit) return {status:409,error:"原任务超过腾讯云体验环境可用期限。原记录已保留。"};
  await ensureTransfer(db);
  const done = {id,migrated:true};
  const prior=await db.prepare("SELECT state FROM duty_hours_transfer WHERE task=?").bind(id).first();
  if (prior?.state==="done") return done;
  if (!prior) {
    try { await checkReceiver(sign); }
    catch { return {status:503,error:"腾讯云连接暂不可用，尚未切换。请稍后重试。"}; }
    await db.prepare(`INSERT INTO duty_hours_transfer(task,state)
      SELECT id,'pending' FROM duty_hours_tasks WHERE id=? AND owner=? AND ${live} AND deadline<?
      ON CONFLICT(task) DO NOTHING`).bind(id,user,limit).run();
  }
  const task=await db.prepare(`SELECT t.id,t.signature,t.months,t.deadline,t.closed,f.state,f.digest
    FROM duty_hours_tasks t JOIN duty_hours_transfer f ON t.id=f.task
    WHERE t.id=? AND t.owner=? AND ${live}`).bind(id,user).first();
  if (!task) return missing;
  if (task.state==="done") return done;
  const data=await snapshot(db,task,owner);
  const bytes=utf8.encode(JSON.stringify({id,snapshot:data}));
  if (bytes.length>cap) {
    // Deterministically too large. No attempt for this snapshot can have
    // reached the receiver, so keep the original usable.
    await db.prepare("DELETE FROM duty_hours_transfer WHERE task=? AND state='pending' AND digest IS NULL")
      .bind(id).run();
    return {status:413,error:"原任务过大，已保留记录，请联系管理员。"};
  }
  // A lost reply can mean the destination already committed. Never unlock
  // the old form on ambiguity. A retry verifies the same receipt in Tencent.
  const {response,digest}=await deliver(id,bytes,sign);
  requireState(response.status===200);
  const receipt=await response.json();
  requireState(receipt?.id===id && receipt.ok===true && receipt.digest===digest);
  const written=await db.prepare(`UPDATE duty_hours_transfer SET state='done',digest=?
    WHERE task=? AND (state='pending' OR digest=?)`).bind(digest,id,digest).run();
  requireState(written.meta.changes===1);
  return done;
}
