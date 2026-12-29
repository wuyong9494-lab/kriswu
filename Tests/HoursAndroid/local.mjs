import { createServer } from "node:http";
import { randomBytes, createCipheriv, createHash } from "node:crypto";
import { DatabaseSync } from "node:sqlite";
import { resolve } from "node:path";

const base = resolve("Services/WuMindGateway");
const { makeEnv } = await import(base+"/test/media-fixture.mjs");
const { handleDutyHours } = await import(base+"/src/duty-hours.js");
const { dutyHoursPage, dutyHoursCoverPath } = await import(base+"/src/duty-hours-web.js");
const { coverPNG } = await import(base+"/src/duty-hours-cover.js");

export async function fixture() {
  const local = "http://127.0.0.1:18385";
  const id = randomBytes(16).toString("hex"), owner = randomBytes(16).toString("hex");
  const ref = randomBytes(16).toString("hex"), salt = randomBytes(32).toString("hex");
  const path = "/hours/" + id;
  const digest = prefix => createHash("sha256").update(prefix + ":" + salt + ":测试人员:0012").digest();
  const sqlite = new DatabaseSync(":memory:"), { DB } = makeEnv(sqlite);
  const rows = [{code:"P101",title:"日常运行维护"}, {code:"P202",title:"运行数据整理"}];
  const iv = randomBytes(12), c = createCipheriv("aes-256-gcm",digest("key"),iv);
  const box = Buffer.concat([iv,c.update(JSON.stringify(rows)),c.final(),c.getAuthTag()]).toString("base64");
  async function manage(action, data={}) {
    const r = await handleDutyHours(new Request(local+"/v1/hours/"+action,{
      method:"POST",body:JSON.stringify({id,...data}),headers:{"Content-Type":"application/json"}
    }), {DB}, owner);
    if (!r.ok) throw Error("Fixture "+action+" failed");
    return r.json();
  }
  await manage("create", {
    deadline:Math.floor(Date.now()/1000)+3600, months:[{key:"2026-11",days:21}],
    members:[{ref,count:2,proof:digest("proof").toString("hex"),box}]
  });
  let submits = 0;
  async function route(req) {
    if (req.headers.host !== "127.0.0.1:18385") return new Response(null,{status:403});
    if (req.url === "/start") return Response.redirect(local+path+"#"+salt,302);
    if (req.url === path) return dutyHoursPage(local);
    if (req.url === dutyHoursCoverPath) return new Response(Buffer.from(coverPNG,"base64"),{headers:{"Content-Type":"image/png"}});
    if (req.method !== "POST" || !["/v1/hours/form","/v1/hours/submit"].includes(req.url)) return new Response(null,{status:404});
    if (req.url.endsWith("/submit")) submits++;
    const chunks = [];
    for await (const chunk of req) chunks.push(chunk);
    return handleDutyHours(new Request(local+req.url, {
      headers:{"Content-Type":req.headers["content-type"]}, method:"POST",body:Buffer.concat(chunks)
    }),{DB},null);
  }
  const server = createServer(async (req,res) => {
    try {
      const r = await route(req);
      res.writeHead(r.status,Object.fromEntries(r.headers));
      res.end(Buffer.from(await r.arrayBuffer()));
    } catch { res.writeHead(500); res.end(); }
  });
  await new Promise(done=>server.listen(18385,"127.0.0.1",done));
  return {
    verify:async()=>{
      const status = await manage("status");
      return submits===1 && status.members.length===1 &&
        JSON.stringify(status.members[0].values)==="[[12],[9]]";
    },
    close:()=>{ server.close(); server.closeAllConnections(); sqlite.close(); }
  };
}
