import { test } from "node:test";
import assert from "node:assert/strict";
import { createRequire } from "node:module";
import { createCipheriv, createDecipheriv, createHash, randomBytes } from "node:crypto";
import { runInNewContext } from "node:vm";
import { dutyHoursPage } from "../src/duty-hours-web.js";

const script = html => html.match(/<script nonce="[^"]+">([\s\S]+?)<\/script>/)[1];
const random = () => randomBytes(16).toString("hex");
const id = random(), secret = random() + random();
const path = "/hours/" + id;
const origin = "https://hours.invalid";
const cover = origin + "/hours/cover-v1.png";

test("the landing page only references its static cover and has fresh CSP nonces, no cache or referrer", async () => {
  const response = dutyHoursPage(origin);
  const html = await response.text();
  const csp = response.headers.get("content-security-policy");
  assert.notEqual(csp, dutyHoursPage(origin).headers.get("content-security-policy"));
  assert.match(csp, /frame-ancestors 'none'/);
  assert.match(csp, /form-action 'none'/);
  assert.match(csp, /default-src 'none'/);
  assert.match(csp, /connect-src 'self'/);
  assert.match(csp, /img-src 'self';/);
  assert.match(response.headers.get("cache-control"), /no-store/);
  assert.equal(response.headers.get("referrer-policy"), "no-referrer");
  for (const type of ["style", "script"]) {
    const nonce = html.match(new RegExp('<' + type + ' nonce="(\\w+)">'))[1];
    assert.ok(csp.includes(type + "-src 'nonce-" + nonce + "'"));
  }
  assert.doesNotMatch(html, /innerHTML|outerHTML|document\.write|sendBeacon|og:url|rel="canonical"/);
  assert.deepEqual(html.match(/https?:\/\/[^"\s]+/g), [cover,cover,cover]);
  assert.match(html, /property="og:title" content="部门工时填报"/);
  assert.match(html, /property="og:description" content="核对姓名和工号，按项目填写出勤天数。"/);
  assert.match(html, /property="og:image:width" content="320"/);
  assert.match(html, /property="og:image:height" content="320"/);
  assert.ok(html.includes('property="og:image" content="' + cover + '"'));
  assert.ok(html.includes('rel="icon" type="image/png" sizes="320x320" href="' + cover + '"'));
  assert.match(html, /viewport-fit=cover/);
});

function boot(client, hash) {
  const elements = {};
  const getElementById = name => elements[name] ||= {
    disabled: true, focus() {}, scrollIntoView() {}, reset() {},
  };
  const storage = new Map(), sent = [];
  runInNewContext(client, {
    document: { getElementById }, location: { pathname: path, hash },
    crypto, TextEncoder, AbortController, clearTimeout, setTimeout,
    window: { crypto, TextEncoder, AbortController, addEventListener() {} },
    localStorage: { getItem:k => storage.get(k), setItem:(k,v) => storage.set(k,v) },
    fetch: async (url, opts) => {
      sent.push({url,body:JSON.parse(opts.body)});
      return Response.json({error:"核对失败"},{status:403});
    },
  });
  return { getElementById, elements, storage, sent };
}

test("stripped links stop before collecting identity, with recovery instructions", async () => {
  const client = script(await dutyHoursPage(origin).text());
  for (const fragment of ["", "#", "#" + secret.slice(1), "#" + secret + "?fake"]) {
    const { elements, storage, sent } = boot(client, fragment);
    assert.equal(elements.login.hidden, true);
    assert.match(elements.status.textContent, /完整链接/);
    assert.equal(sent.length + storage.size, 0);
  }
});

test("only the proof and scoped device token accompany a form request; leading zeros survive", async () => {
  const { elements, getElementById: $, storage, sent } = boot(script(await dutyHoursPage(origin).text()), "#" + secret);
  $("name").value = " 测试人员 ";
  $("employee").value = " 0012 ";
  const open = () => elements.identity.onsubmit({preventDefault() {}});
  await Promise.all([open(), open()]);
  assert.equal(sent.length, 1);
  const { body, url } = sent[0];
  assert.equal(url, "/v1/hours/form");
  assert.match(body.device, /^[a-f0-9]{32}$/);
  const proof = createHash("sha256").update("proof:" + secret + ":测试人员:0012").digest("hex");
  assert.deepEqual(body, {device:body.device, id, proof});
  assert.deepEqual([...storage.values()], [body.device]);
  assert.equal(elements.status.textContent, "核对失败");
  await open();
  assert.deepEqual(sent[1].body, body);
});

// Optional full integration. No real identities, credentials or network.
// HOURS_CHROMIUM=/usr/bin/chromium node --test test/duty-hours-web.test.mjs
test("mobile employee workflow against in-memory D1", { skip: !process.env.HOURS_CHROMIUM, timeout: 45000 }, async t => {
  const { chromium } = createRequire(import.meta.url)("playwright");
  const { DatabaseSync } = await import("node:sqlite");
  const { makeEnv } = await import("./media-fixture.mjs");
  const { handleDutyHours } = await import("../src/duty-hours.js");
  const sqlite = new DatabaseSync(":memory:");
  t.after(() => sqlite.close());
  const { DB } = makeEnv(sqlite);
  const { coverPNG } = await import("../src/duty-hours-cover.js");
  const owner = random(), ref = random(), secondRef = random();
  async function manage(action, params) {
    const r = await handleDutyHours(new Request(origin + "/v1/hours/" + action, {
      method:"POST",body:JSON.stringify({id,...params}),headers:{"Content-Type":"application/json"}
    }), { DB }, owner);
    assert.equal(r.status, 200);
    return r.json();
  }
  const seal = (key, value) => {
    const nonce = randomBytes(12);
    const c = createCipheriv("aes-256-gcm",key,nonce);
    return Buffer.concat([nonce,c.update(JSON.stringify(value)),c.final(),c.getAuthTag()]).toString("base64");
  };
  const suffix = secret + ":测试人员:0012";
  const proof = createHash("sha256").update("proof:" + suffix).digest("hex");
  const key = createHash("sha256").update("key:" + suffix).digest();
  const projects = Array.from({length:7},(_,i) => ({code:"P00" + i,title:"测试项目 " + i}));
  projects[1].title = "<img src=x>项目二";
  const box = seal(key,projects);
  const second = secret + ":另一人:0040";
  const secondKey = createHash("sha256").update("key:" + second).digest();
  const secondProof = createHash("sha256").update("proof:" + second).digest("hex");
  const single = [{code:"OTHER",title:"第二人的项目",start:"",end:""}];
  await manage("create", {deadline:Math.floor(Date.now()/1000)+3600, members:[
    {ref,proof,box,count:7},{ref:secondRef,proof:secondProof,box:seal(secondKey,single),count:1}],
    months:[{key:"2026-11",days:21},{key:"2026-12",days:23}]});
  const browser = await chromium.launch({executablePath:process.env.HOURS_CHROMIUM});
  t.after(() => browser.close());
  const page = await browser.newPage({viewport:{width:360,height:780}, isMobile:true, hasTouch:true});
  page.setDefaultTimeout(4000);
  const problems = [];
  page.on("pageerror", e=>problems.push(e.message));
  let submissions = 0, drop = false, offline = false;
  await page.route("**/*", async route => {
    const req = route.request();
    const url = new URL(req.url());
    let response;
    if (url.origin !== origin) return route.abort();
    if (url.pathname === path) response = dutyHoursPage(origin);
    else if (url.href === cover) {
      if (await req.headerValue("referer")) problems.push("Unexpected image referrer");
      response = new Response(Buffer.from(coverPNG,"base64"), {headers:{"Content-Type":"image/png"}});
    }
    else if (["/v1/hours/form","/v1/hours/submit"].includes(url.pathname)) {
      if (offline) return route.abort();
      const headers = await req.allHeaders();
      if (headers.origin !== origin || (headers.referer && headers.referer !== origin + "/")) problems.push("Unexpected request origin or referrer");
      response = await handleDutyHours(new Request(url, {
        method:req.method(),headers,body:req.postData(),
      }), {DB}, null);
      if (url.pathname.endsWith("/submit")) {
        const submitted = req.postData();
        if (/2026-11|手填项目|目录末项|123-test/.test(submitted)) problems.push("Plaintext extras");
        submissions++;
        if (drop) return route.abort();
      }
    } else return route.abort();
    await route.fulfill({status:response.status,body:Buffer.from(await response.arrayBuffer()),headers:Object.fromEntries(response.headers)});
  });
  const fits = async () => assert.ok(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
  const open = async (name = "测试人员", number = "0012") => {
    await page.fill("#name",name);
    await page.fill("#employee",number);
    await page.click("#open");
  };
  const stored = () => page.waitForSelector('#draftBox[aria-busy="false"]:visible');
  const draftCount = () => page.evaluate(() => Object.keys(localStorage).filter(k => k.startsWith("yong.hours.edit.")).length);
  await page.goto(origin + path + "#" + secret);
  assert.deepEqual(await page.locator(".brand img").evaluate(img => [img.naturalWidth,img.naturalHeight]),[320,320]);
  await fits();
  await open();
  await page.waitForSelector("#edit");
  await fits();
  assert.equal(await page.locator("#entries img").count(),0);
  const fields = page.locator("#entries input");
  await fields.first().fill("1.125");
  assert.ok(await page.isDisabled("#review"));
  await fields.first().fill("1.25");
  await page.locator("#entries button").nth(1).click();
  assert.equal(await fields.nth(1).inputValue(),"19.75");
  assert.match(await page.locator("#months small").first().innerText(),/已分配完/);
  assert.match(await page.locator("#months small").last().innerText(),/还差 23 天/);
  await stored();
  assert.equal(await draftCount(),1);
  page.once("dialog",dialog=>dialog.accept());
  await page.click("#exit");
  await open("另一人","0040");
  await page.waitForSelector("#edit");
  assert.equal(await fields.count(),1);
  assert.equal(await fields.first().inputValue(),"");
  assert.ok(await page.isHidden("#draftBox"));
  await page.click("#exit");
  await open();
  await page.waitForSelector("#edit");
  assert.match(await page.innerText("#draftStatus"),/已恢复/);
  assert.equal(await fields.nth(1).inputValue(),"19.75");
  await page.click("#next");
  assert.equal(await page.locator("#months button").nth(1).getAttribute("aria-pressed"),"true");
  await page.click("#recentOnly");
  assert.equal(await page.locator("#entries input:visible").count(),2);
  assert.deepEqual(await page.locator("#entries input:visible").evaluateAll(fields=>fields.map(f=>f.value)),["",""]);
  await page.click("#recentOnly");
  await page.fill("#filter","P003");
  await page.locator("#entries button:visible").click();
  await page.fill("#filter","");
  assert.equal(await fields.nth(3).inputValue(),"23");
  await page.click("#enteredOnly");
  assert.equal(await page.locator("#entries input:visible").count(),1);
  await page.click("#enteredOnly");
  await page.click("#review");
  assert.ok(await page.isHidden("#agreement"));
  // Neither the submit nor the first verification reaches the service.
  offline = true;
  await page.click("#send");
  await page.waitForSelector("#reload:enabled");
  assert.ok(await page.isDisabled("#send"));
  assert.ok(await page.isDisabled("#back"));
  await page.click("#reload");
  await page.waitForFunction(() => document.querySelector("#status").textContent.includes("网络中断"));
  assert.ok(await page.isDisabled("#send"));
  offline = false;
  await page.click("#reload");
  await page.waitForSelector("#send:enabled");
  assert.match(await page.innerText("#status"),/已保留填写内容/);
  assert.equal(submissions,0);
  await page.click("#send");
  await page.waitForSelector("#done");
  assert.equal(submissions,1);
  assert.equal(await draftCount(),0);
  const member = (await manage("status")).members.find(m=>m.ref===ref);
  assert.deepEqual(member.values.slice(0,4), [[1.25,0],[19.75,0],[0,0],[0,23]]);
  await manage("return",{ref,version:member.version});
  await page.click("#exit");
  await open();
  await page.waitForSelector("#edit");
  assert.match(await page.innerText("#editorTitle"),/退回/);
  assert.equal(await fields.first().inputValue(),"");
  await page.emulateMedia({colorScheme:"dark"});
  await page.setViewportSize({width:320,height:620});
  await page.evaluate(() => document.documentElement.style.fontSize = "22px");
  await fits();
  await fields.first().fill(".25");
  await page.click("#review");
  await fits();
  assert.ok(await page.isDisabled("#send"));
  await page.check("#confirm");
  drop = true;
  await page.click("#send");
  await page.waitForSelector("#reload:enabled");
  assert.ok(await page.isDisabled("#send"));
  assert.ok(await page.isDisabled("#confirm"));
  await page.locator("#send").evaluate(button => button.click());
  assert.equal(submissions,2);
  page.once("dialog", dialog => dialog.accept());
  await page.click("#reload");
  await page.waitForSelector("#done");
  assert.equal(submissions,2);

  // Upgrade a running task. The link and the existing (pre-upgrade) values survive.
  drop = false;
  assert.equal(await page.isHidden("#addProject"),true);
  const catalog = Array.from({length:1202},(_,i) =>
    ({code:"P" + String(i).padStart(3,"0"),title:"目录项目 " + i,start:"2026-01-01",end:""}));
  catalog.at(-1).title = "目录末项";
  catalog.at(-1).end = "2026-09-30";
  const infoBox = seal(key,{joined:"2024-02-11",departure:"",
    recentProjectCodes:["p000","P010","p010","NOT-IN-THIS-TASK"],
    projects:projects.map(p=>({...p,start:"2025-03-01",end:""}))});
  const catalogBox = seal(createHash("sha256").update("catalog:" + secret).digest(), catalog);
  // Upgrade while an employee is editing the previous submission. Verify
  // the 409 unlocks into the new editor and preserves the unsent draft.
  await page.click("#modify");
  await fields.first().fill("0.5");
  await page.click("#review");
  await page.check("#confirm");
  await manage("enhance",{format:2,catalogBox,members:[{ref,infoBox},
    {ref:secondRef,infoBox:seal(secondKey,{joined:"",departure:"",projects:single})}]});
  await page.click("#send");
  await page.waitForSelector("#reload:enabled");
  assert.ok(await page.isDisabled("#send"));
  await page.click("#reload");
  await page.waitForSelector("#addProject");
  assert.equal(await fields.first().inputValue(),"0.5");
  assert.equal((await manage("status",{format:2})).members.find(m=>m.ref===ref).values[0][0],0.25);
  await page.click("#recentOnly");
  assert.equal(await page.locator("#suggestions button").count(),1);
  assert.equal(await page.locator("#entries input:visible").count(),1);
  assert.match(await page.innerText("#suggestions"),/P010/);
  await page.click("#suggestions button");
  assert.equal(await fields.last().inputValue(),"");
  await page.locator("#entries .remove").last().click();
  assert.equal(await fields.count(),7);
  assert.equal(await page.innerText("#joined"),"2024-02-11");
  assert.match(await page.innerText("#employmentState"),/在职/);
  await fits();
  await page.click("#changeDeparture");
  await page.fill("#departure","2024-01-01");
  await page.click("#review");
  assert.match(await page.innerText("#status"),/不得早于/);
  await page.fill("#departure","2026-11-23");
  await page.click("#next");
  await fields.first().fill("5");
  await page.click("#review");
  assert.match(await page.innerText("#status"),/不在任职期间/);
  await fields.first().fill("");
  await page.locator("#months button").first().click();
  await page.click("#addProject");
  await fits();
  assert.equal(await page.locator("#results button").count(),20);
  assert.ok(await page.locator("#results button").first().isEnabled());
  await page.fill("#catalogSearch","P000");
  assert.ok(await page.locator("#results button").first().isDisabled());
  await page.fill("#catalogSearch","目录末项");
  await page.locator("#results button").click();
  await page.click("#review");
  assert.match(await page.innerText("#status"),/至少一个月/);
  await fields.last().fill("1.5");
  await page.click("#addProject");
  await page.fill("#catalogSearch","p1201");
  assert.ok(await page.locator("#results button").isDisabled());
  await page.click("#showCustom");
  await fits();
  await page.fill("#customCode","p000");
  await page.fill("#customTitle","手填项目");
  await page.click("#addCustom");
  assert.match(await page.innerText("#customWarning"),/已有相同编号/);
  await page.fill("#customCode","123-test");
  await page.fill("#customStart","2026-11-05");
  await page.fill("#customEnd","2026-11-04");
  await page.click("#addCustom");
  assert.match(await page.innerText("#customWarning"),/不能早于/);
  await page.fill("#customEnd","");
  await page.click("#addCustom");
  await fields.last().fill("2");
  await stored();
  assert.ok(await page.evaluate(([fragment,proof])=>{
    const storage=JSON.stringify(localStorage);
    return !storage.includes(fragment) && !storage.includes(proof) &&
      !/测试人员|项目|123-test|2026-11|2024-02/.test(storage);
  }, [secret,proof]));
  await page.reload();
  await open();
  await page.waitForSelector("#edit");
  assert.match(await page.innerText("#draftStatus"),/已恢复/);
  assert.equal(await page.inputValue("#departure"),"2026-11-23");
  assert.equal(await fields.last().inputValue(),"2");
  assert.equal(await fields.first().inputValue(),"0.5");
  assert.equal(submissions,3);
  await page.click("#review");
  await fits();
  assert.match(await page.innerText("#reason"),/项目期外/);
  assert.match(await page.innerText("#reason"),/手填/);
  await page.check("#confirm");
  await page.click("#send");
  await page.waitForSelector("#done");
  assert.equal(submissions,4);
  assert.equal(await draftCount(),0);
  const enhanced = (await manage("status",{format:2})).members.find(m=>m.ref===ref);
  assert.equal(enhanced.addedCount,2);
  assert.deepEqual(enhanced.values.slice(7),[[1.5,0],[2,0]]);
  const data = Buffer.from(enhanced.extrasBox,"base64");
  const d = createDecipheriv("aes-256-gcm",key,data.subarray(0,12));
  d.setAuthTag(data.subarray(-16));
  assert.deepEqual(JSON.parse(Buffer.concat([d.update(data.subarray(12,-16)),d.final()])),{
    departure:"2026-11-23",additions:[catalog.at(-1),{code:"123-test",title:"手填项目",start:"2026-11-05",end:""}],
  });
  await page.click("#exit");
  assert.equal(await page.inputValue("#departure"),"");
  assert.equal(await page.innerText("#results"),"");
  await open();
  await page.waitForSelector("#done");
  assert.match(await page.innerText("#employmentReview"),/2026-11-23/);
  assert.match(await page.innerText("#details"),/手填项目/);
  await page.click("#modify");
  page.once("dialog", dialog => dialog.accept());
  await page.locator("#entries .remove").last().click();
  assert.equal(await fields.count(),8);
  await page.click("#changeDeparture");
  assert.ok(await page.isHidden("#departure"));
  await stored();
  assert.equal(await draftCount(),1);
  await manage("return",{format:2,ref,version:enhanced.version});
  page.once("dialog", dialog => dialog.accept());
  await page.click("#exit");
  await open();
  await page.waitForSelector("#edit");
  assert.equal(await fields.count(),7);
  assert.equal(await page.inputValue("#departure"),"");
  assert.equal(await draftCount(),0);
  assert.ok(await page.isVisible("#returned"));
  await fields.first().fill("2");
  await stored();
  page.once("dialog", dialog => dialog.accept());
  await page.click("#discardDraft");
  assert.equal(await draftCount(),0);
  assert.equal(await fields.first().inputValue(),"");
  // An organizer's seal must survive request cleanup and checkbox events.
  await fields.first().fill("1");
  await page.click("#review");
  await page.check("#confirm");
  await manage("close",{format:2});
  await page.click("#send");
  await page.waitForFunction(() => document.querySelector("#send").textContent === "已结束");
  await page.dispatchEvent("#confirm","change");
  assert.ok(await page.isDisabled("#send"));
  assert.ok(await page.isHidden("#reload"));
  assert.match(await page.innerText("#status"),/已结束/);
  await page.locator("#send").evaluate(button => button.click());
  assert.equal(submissions,5);
  assert.equal(await draftCount(),0);
  assert.deepEqual(problems,[]);
});
