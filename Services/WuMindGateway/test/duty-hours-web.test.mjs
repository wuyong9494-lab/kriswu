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
const cover = origin + "/hours/cover-v2.png";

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
    document: { getElementById }, location: { origin, pathname: path, hash }, URL,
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

test("an interrupted download offers retry before the main client can start", async () => {
  const html = await dutyHoursPage(origin).text();
  const early = html.match(/<script id="openingGuard" nonce="([^"]+)">([\s\S]+?)<\/script>/);
  assert.ok(early && html.includes('<script nonce="' + early[1] + '">'));
  assert.ok(html.indexOf(early[0]) < html.indexOf('id="identity"'));
  for (const ready of [true,false]) {
    let timer, reloads = 0;
    const el = {opening:{hidden:false},retryOpening:{hidden:true},openingMessage:{}};
    runInNewContext(early[2], {document:{getElementById:id=>el[id]},
      window:{setTimeout:f=>{timer=f;}}, location:{reload:()=>{reloads++;}}});
    el.opening.hidden = ready;
    timer();
    assert.equal(el.retryOpening.hidden, ready);
    if (!ready) {
      assert.match(el.openingMessage.textContent,/检查网络/);
      el.retryOpening.onclick();
      assert.equal(reloads,1);
    }
  }
});

test("stripped links stop before collecting identity, with recovery instructions", async () => {
  const client = script(await dutyHoursPage(origin).text());
  for (const fragment of ["", "#", "#" + secret.slice(1), "#" + secret + "?fake"]) {
    const { elements, storage, sent } = boot(client, fragment);
    assert.equal(elements.login.hidden, true);
    assert.match(elements.status.textContent, /完整链接/);
    assert.equal(sent.length + storage.size, 0);
  }
});

test("only complete invitations with known WeChat suffixes reach the identity step", async () => {
  const client = script(await dutyHoursPage(origin).text());
  const valid = ["?from=groupmessage", "&from=timeline&isappinstalled=1",
    "?from=singlemessage&isappinstalled=0#wechat_redirect", "#wechat_redirect"];
  for (const suffix of valid) {
    const { elements, storage, sent } = boot(client, "#" + secret + suffix);
    assert.equal(elements.login.hidden,false);
    assert.equal(elements.open.disabled,false);
    assert.equal(sent.length + storage.size,0);
  }
  for (const suffix of ["0","?from=unknown","&from=groupmessage&next=x","#wechat_redirect1"]) {
    const { elements } = boot(client,"#" + secret + suffix);
    assert.equal(elements.login.hidden,true);
  }
});

test("recovery accepts the same exact task only, never uploads the pasted message", async () => {
  const client = script(await dutyHoursPage(origin).text());
  const { elements, storage, sent, getElementById:$ } = boot(client, "");
  assert.equal(elements.restore.hidden,false);
  const full = origin + path + "#" + secret;
  for (const invalid of ["",secret,origin + path + "?invite=" + secret,full.slice(0,-1),
    full.replace(id,random()),full.replace(origin,"https://unrelated.invalid"),
    full.replace("https://","https://name@"),full + "\n" + full]) {
    $("inviteText").value = invalid;
    $("restoreLink").onclick();
    assert.equal(elements.login.hidden,true);
    assert.equal($("inviteText").value,"");
  }
  $("inviteText").value = "测试工时填报\n请按时提交\n" + full + "?from=groupmessage";
  $("restoreLink").onclick();
  assert.equal(elements.restore.hidden,true);
  assert.equal(elements.login.hidden,false);
  assert.equal($("inviteText").value,"");
  assert.equal(sent.length + storage.size,0);
  $("name").value = "测试人员";
  $("employee").value = "0012";
  await elements.identity.onsubmit({preventDefault() {}});
  assert.equal(sent.length,1);
  assert.ok(!JSON.stringify([sent,[...storage]]).includes(secret));
  assert.ok(sent[0].body.proof === createHash("sha256").update("proof:" + secret + ":测试人员:0012").digest("hex"));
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
// Set HOURS_WEBKIT to Playwright's WebKit executable for the same flow on WebKit.
// HOURS_CHROMIUM=/usr/bin/chromium node --test --test-name-pattern=Android test/duty-hours-web.test.mjs
const employeeEngine = process.env.HOURS_WEBKIT ? "webkit" : "chromium";
const executablePath = process.env.HOURS_WEBKIT || process.env.HOURS_CHROMIUM;
test("mobile employee workflow against in-memory D1 · " + employeeEngine,
    { skip: !executablePath, timeout: 90000 }, t => employeeWorkflow(t,employeeEngine,executablePath));
for (const profile of ["Chrome","WeChat"]) {
  test("Android touch emulation · " + profile + " · in-memory D1",
    { skip: !process.env.HOURS_CHROMIUM, timeout: 45000 },
    t => employeeWorkflow(t,"chromium",process.env.HOURS_CHROMIUM,profile));
}

for (const count of [1,12]) {
  test("Month navigation · " + count + " columns · " + employeeEngine,
    { skip: !executablePath, timeout: 25000 },
    t => employeeWorkflow(t,employeeEngine,executablePath,null,count));
}

async function employeeWorkflow(t,engine,executablePath,android,monthCount) {
  const playwright = createRequire(import.meta.url)("playwright");
  const browserType = playwright[engine];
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
    months:monthCount ? Array.from({length:monthCount},(_,i) => ({
      key:new Date(Date.UTC(2026,10+i,1)).toISOString().slice(0,7),days:21
    })) : [{key:"2026-11",days:21},{key:"2026-12",days:23}]});
  const browser = await browserType.launch({executablePath});
  t.after(() => browser.close());
  const wechat = android === "WeChat";
  const pixel = playwright.devices["Pixel 7"];
  const page = await browser.newPage(android ? {
    ...pixel, locale:"zh-CN", reducedMotion:"reduce", colorScheme:wechat ? "dark" : "light",
    userAgent: wechat
      ? pixel.userAgent.replace(") AppleWebKit","; wv) AppleWebKit").replace("Chrome/","Version/4.0 Chrome/") +
        " MicroMessenger/8.0.49 Language/zh_CN"
      : pixel.userAgent,
    viewport:wechat ? {width:360,height:732} : pixel.viewport,
  } : {viewport:{width:360,height:780}, isMobile:true, hasTouch:true});
  page.setDefaultTimeout(4000);
  const problems = [];
  page.on("pageerror", e=>problems.push(e.message));
  await page.addInitScript(() => {
    window.violations = [];
    document.addEventListener("securitypolicyviolation",e=>window.violations.push(e.effectiveDirective));
  });
  let submissions = 0, drop = false, offline = false, reads = 0;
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
      if (url.pathname.endsWith("/form")) reads++;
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
  if (android) {
    const catalog = projects.map(p=>({...p,start:"2026-01-01",end:""}));
    const infoBox = seal(key,{joined:"2025-01-01",departure:"",projects:catalog});
    const catalogBox = seal(createHash("sha256").update("catalog:" + secret).digest(),catalog);
    await manage("enhance",{format:2,catalogBox,members:[{ref,infoBox},
      {ref:secondRef,infoBox:seal(secondKey,{joined:"",departure:"",projects:single})}]});
    await androidEmployee({page,wechat,fits,stored,draftCount});
    assert.equal(submissions,1);
    const member = (await manage("status",{format:2})).members.find(m=>m.ref===ref);
    assert.equal(member.addedCount,1);
    assert.deepEqual(member.values[0],[20.75,0]);
    assert.deepEqual(member.values.at(-1),[0.25,0]);
    assert.deepEqual(problems,[]);
    return;
  }
  if (monthCount === 1) {
    await page.goto(origin + path + "?from=groupmessage");
    assert.ok(await page.isHidden("#login"));
    await page.fill("#inviteText","本月工时\n" + origin + path + "#" + secret);
    await page.tap("#restoreLink");
    assert.equal(await page.inputValue("#inviteText"),"");
    assert.ok(await page.isHidden("#restore"));
    assert.equal(await page.evaluate(() => location.hash),"");
  } else {
    await page.goto(origin + path + "#" + secret + (monthCount === 12 ? "?from=groupmessage&isappinstalled=0" : ""));
  }
  await page.waitForFunction(() => document.querySelector(".brand img").naturalWidth > 0);
  assert.ok(await page.isHidden("#opening"));
  assert.deepEqual(await page.locator(".brand img").evaluate(img => [img.naturalWidth,img.naturalHeight]),[320,320]);
  await fits();
  await open();
  await page.waitForSelector("#edit");
  await fits();
  assert.equal(await page.locator("#entries img").count(),0);
  const tabs = page.locator("#monthStrip button");
  if (monthCount) {
    assert.equal(await tabs.count(),monthCount);
    assert.equal(await page.isDisabled("#openMonths"),monthCount === 1);
    assert.equal(await page.isVisible("#monthStrip"),monthCount > 1);
    if (monthCount > 1) {
      assert.match(await tabs.first().innerText(),/2026年11月/);
      await page.click("#searchToggle");
      await page.fill("#filter","P003");
      await page.tap("#openMonths");
      await page.tap("#months button:last-child");
      assert.equal(await page.inputValue("#filter"),"");
      assert.match(await page.innerText("#monthLabel"),/2027年10月/);
      assert.equal(await tabs.last().getAttribute("aria-pressed"),"true");
      assert.ok(await tabs.last().evaluate(el => el.getBoundingClientRect().right <= innerWidth + 1));
      await fits();
      await tabs.first().tap();
      assert.match(await page.innerText("#monthLabel"),/2026年11月/);
    }
    assert.equal(submissions,0);
    assert.deepEqual(problems,[]);
    return;
  }
  assert.equal(await tabs.count(),2);
  assert.ok(await tabs.first().isVisible());
  assert.equal(await tabs.first().getAttribute("aria-pressed"),"true");
  await tabs.last().tap();
  assert.match(await page.innerText("#monthLabel"),/2026年12月/);
  await tabs.first().tap();
  assert.equal(await page.innerText("#dialTotal"),"0");
  assert.equal(submissions,0);
  const fields = page.locator("#entries .project");
  const edit = async (row,value) => {
    await row.click();
    await page.fill("#amount",value);
    await page.click("#finishDay");
  };
  const amount = row => row.locator(".value b").textContent();
  // Batch allocation excludes explicit zero and filled rows. Integer remainders
  // are visible before confirming, and a single undo restores the full month.
  await edit(fields.first(),"0");
  await edit(fields.nth(1),"1.01");
  await page.tap("#splitToggle");
  await fits();
  const choices = page.locator("#splitChoices label");
  assert.equal(await choices.count(),5);
  assert.deepEqual(await page.locator("#splitChoices b").allTextContents(),
    ["4 天","4 天","4 天","4 天","3.99 天"]);
  await page.tap("#review");
  assert.ok(await page.isHidden("#reviewPane"));
  assert.equal(await page.innerText("#dialTotal"),"1.01");
  await choices.nth(4).tap();
  assert.match(await page.innerText("#splitApply"),/19.99 天分给 4 个项目/);
  await page.tap("#splitApply");
  assert.equal(await page.innerText("#dialTotal"),"21");
  assert.deepEqual(await page.locator("#entries .value b").allTextContents(),["0","1.01","5","5","5","4.99","0"]);
  assert.ok(await page.isHidden("#splitToggle"));
  await page.tap("#undo");
  assert.equal(await page.innerText("#dialTotal"),"1.01");
  assert.equal(await amount(fields.first()),"0");
  assert.equal(await amount(fields.nth(1)),"1.01");
  assert.equal(await amount(fields.nth(2)),"—");
  await edit(fields.first(),"");
  await edit(fields.nth(1),"");
  await page.tap("#splitToggle");
  await tabs.last().tap();
  assert.ok(await page.isHidden("#splitPlan"));
  assert.equal(await page.innerText("#dialTotal"),"0");
  await tabs.first().tap();
  const initialColor = await page.locator("#review").evaluate(el => getComputedStyle(el).backgroundColor);
  await page.emulateMedia({colorScheme:"dark"});
  assert.notEqual(await page.locator("#review").evaluate(el => getComputedStyle(el).backgroundColor),initialColor);
  await fits();
  await page.emulateMedia({colorScheme:"light"});
  // The last row can scroll above the opaque, safe-area aware action dock.
  assert.equal(await page.locator(".dock").evaluate(el=>getComputedStyle(el).backgroundColor),"rgb(251, 252, 255)");
  await fields.last().evaluate(el=>el.scrollIntoView({block:"center"}));
  assert.ok(await fields.last().evaluate(el=>el.getBoundingClientRect().bottom <= document.querySelector(".dock").getBoundingClientRect().top));
  await fields.last().tap();
  assert.match(await page.innerText("#dayTitle"),/项目 6/);
  assert.ok(await page.locator("#valueLine label").evaluate(el=>{
    const field = el.querySelector("input");
    return field.getBoundingClientRect().right + 7 <= el.querySelector("span").getBoundingClientRect().left;
  }));
  await page.click("#cancelDay");
  await fields.first().click();
  await page.fill("#amount","1.125");
  assert.ok(await page.isDisabled("#finishDay"));
  assert.ok(await page.isDisabled("#nextDay"));
  assert.match(await page.innerText("#balance"),/两位小数/);
  await page.fill("#amount","");
  for (const key of ["1",".","2","5"]) await page.locator("#digits").getByText(key,{exact:true}).tap();
  assert.equal(await page.inputValue("#amount"),"1.25");
  await page.emulateMedia({colorScheme:"dark"});
  await fits();
  assert.ok(await page.isVisible("#daySheet"));
  assert.equal(await page.inputValue("#amount"),"1.25");
  await page.emulateMedia({colorScheme:"light"});
  await page.click("#nextDay");
  assert.match(await page.innerText("#dayTitle"),/项目二/);
  assert.equal(await page.inputValue("#amount"),"");
  await page.click("#fillAmount");
  assert.equal(await page.inputValue("#amount"),"19.75");
  await page.click("#finishDay");
  await page.click("#undo");
  assert.equal(await amount(fields.nth(1)),"—");
  await page.locator("#entries .fill").nth(1).click();
  assert.equal(await amount(fields.nth(1)),"19.75");
  assert.match(await page.locator("#months small").first().innerText(),/已分配完/);
  assert.equal(await page.innerText("#dialTotal"),"21");
  await fields.nth(1).click();
  await page.fill("#amount","19.76");
  assert.ok(await page.isDisabled("#finishDay"));
  assert.ok(await page.isDisabled("#nextDay"));
  assert.match(await page.innerText("#balance"), /上限 21 天.*19.75 天/);
  await page.fill("#amount","31");
  assert.ok(await page.isDisabled("#finishDay"));
  await page.keyboard.press("Escape");
  assert.equal(await amount(fields.nth(1)),"19.75");
  assert.ok(await page.isHidden("#daySheet"));
  assert.match(await page.locator("#months small").last().innerText(),/还差 23 天/);
  await stored();
  assert.equal(await draftCount(),1);
  page.once("dialog",dialog=>dialog.accept());
  await page.click("#exit");
  await open("另一人","0040");
  await page.waitForSelector("#edit");
  assert.equal(await fields.count(),1);
  assert.equal(await page.innerText("#dialTotal"),"0");
  assert.ok(await page.isHidden("#undo"));
  assert.equal(await page.textContent("#dayTitle"),"");
  assert.equal(await amount(fields.first()),"—");
  assert.ok(await page.isHidden("#draftBox"));
  await page.click("#exit");
  await open();
  await page.waitForSelector("#edit");
  assert.match(await page.innerText("#draftStatus"),/已恢复/);
  assert.equal(await amount(fields.nth(1)),"19.75");
  await page.click("#next");
  assert.equal(await page.locator("#months button").nth(1).getAttribute("aria-pressed"),"true");
  await page.click("#recentOnly");
  assert.equal(await page.locator("#entries .project:visible").count(),2);
  assert.deepEqual(await page.locator("#entries .project:visible").evaluateAll(fields=>fields.map(f=>f.querySelector(".value b").textContent)),["—","—"]);
  await page.click("#recentOnly");
  await page.click("#searchToggle");
  await page.fill("#filter","P003");
  await page.locator("#entries .project:visible").click();
  assert.ok(await page.isHidden("#nextDay"));
  await page.click("#cancelDay");
  await page.locator("#entries .fill:visible").click();
  await page.fill("#filter","");
  assert.equal(await amount(fields.nth(3)),"23");
  assert.equal(await amount(fields.first()),"0");
  await fields.nth(3).click();
  await page.fill("#amount","24");
  assert.match(await page.innerText("#balance"),/本月上限 23 天/);
  assert.ok(await page.isDisabled("#finishDay"));
  await page.click("#cancelDay");
  await fields.first().click();
  await page.fill("#amount","0.01");
  assert.match(await page.innerText("#balance"),/此项最多填 0 天/);
  assert.ok(await page.isDisabled("#finishDay"));
  await page.click("#cancelDay");
  await edit(fields.first(),"0");
  assert.equal(await amount(fields.first()),"0");
  await page.click("#undo");
  assert.equal(await amount(fields.first()),"0");
  await page.click("#enteredOnly");
  assert.equal(await page.locator("#entries .project:visible").count(),1);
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
  assert.match(await page.innerText("#receipt"),/合计 .* 天 · 提交版本 [1-9]/);
  const reviewTabs = page.locator("#reviewMonths button");
  assert.equal(await reviewTabs.count(),2);
  const submittedBeforeJump = submissions;
  await reviewTabs.last().tap();
  assert.match(await page.evaluate(()=>document.activeElement.textContent),/2026年12月/);
  assert.equal(submissions,submittedBeforeJump);
  assert.equal(submissions,1);
  assert.equal(await draftCount(),0);
  const member = (await manage("status")).members.find(m=>m.ref===ref);
  assert.deepEqual(member.values.slice(0,4), [[1.25,0],[19.75,0],[0,0],[0,23]]);
  await manage("return",{ref,version:member.version});
  await page.click("#exit");
  await open();
  await page.waitForSelector("#edit");
  assert.match(await page.innerText("#editorTitle"),/退回/);
  assert.equal(await amount(fields.first()),"—");
  await page.emulateMedia({colorScheme:"dark"});
  await page.setViewportSize({width:320,height:620});
  await page.evaluate(() => document.documentElement.style.fontSize = "22px");
  await fits();
  await edit(fields.first(),".25");
  await page.click("#review");
  await fits();
  assert.ok(await page.isDisabled("#send"));
  await page.check("#confirm");
  drop = true;
  const beforeReadback = reads;
  await page.click("#send");
  await page.waitForSelector("#done");
  assert.equal(reads,beforeReadback + 1);
  await page.locator("#send").evaluate(button => button.click());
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
  await edit(fields.first(),"0.5");
  await page.click("#review");
  await page.check("#confirm");
  await manage("enhance",{format:2,catalogBox,members:[{ref,infoBox},
    {ref:secondRef,infoBox:seal(secondKey,{joined:"",departure:"",projects:single})}]});
  await page.click("#send");
  await page.waitForSelector("#reload:enabled");
  assert.ok(await page.isDisabled("#send"));
  await page.click("#reload");
  await page.waitForSelector("#addProject");
  assert.equal(await amount(fields.first()),"0.5");
  assert.equal((await manage("status",{format:2})).members.find(m=>m.ref===ref).values[0][0],0.25);
  await page.click("#recentOnly");
  assert.equal(await page.locator("#suggestions button").count(),1);
  assert.equal(await page.locator("#entries .project:visible").count(),1);
  assert.match(await page.innerText("#suggestions"),/P010/);
  await page.click("#suggestions button");
  assert.equal(await page.inputValue("#amount"),"");
  assert.ok(await page.isVisible("#removeProject"));
  await page.click("#removeProject");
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
  await fields.first().click();
  await page.fill("#amount","5");
  assert.ok(await page.isDisabled("#finishDay"));
  assert.match(await page.innerText("#balance"),/不在任职期间/);
  await page.click("#cancelDay");
  await page.click("#openMonths");
  await page.locator("#months button").first().click();
  await page.click("#addProject");
  await fits();
  assert.equal(await page.locator("#results button").count(),20);
  assert.ok(await page.locator("#results button").first().isEnabled());
  await page.fill("#catalogSearch","P000");
  assert.ok(await page.locator("#results button").first().isDisabled());
  await page.fill("#catalogSearch","mlmx");
  assert.match(await page.innerText("#results"),/目录末项/);
  await page.fill("#catalogSearch","目录末项");
  await page.locator("#results button").click();
  assert.match(await page.innerText("#dayInfo"),/项目期外/);
  await page.click("#cancelDay");
  await page.click("#review");
  assert.ok(await page.isVisible("#reviewPane"));
  assert.match(await page.innerText("#details"),/目录末项/);
  await page.click("#back");
  await edit(fields.last(),"1.5");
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
  await page.fill("#amount","2");
  await page.click("#finishDay");
  await stored();
  assert.ok(await page.evaluate(([fragment,proof])=>{
    const storage=JSON.stringify(localStorage);
    return !storage.includes(fragment) && !storage.includes(proof) &&
      !/测试人员|项目|123-test|2026-11|2024-02/.test(storage);
  }, [secret,proof]));
  assert.deepEqual(await page.evaluate(()=>window.violations),[]);
  await page.reload();
  await open();
  await page.waitForSelector("#edit");
  assert.match(await page.innerText("#draftStatus"),/已恢复/);
  assert.equal(await page.inputValue("#departure"),"2026-11-23");
  assert.equal(await amount(fields.last()),"2");
  assert.equal(await amount(fields.first()),"0.5");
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
  await fields.last().click();
  await page.click("#removeProject");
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
  await edit(fields.first(),"2");
  await stored();
  page.once("dialog", dialog => dialog.accept());
  await page.click("#discardDraft");
  assert.equal(await draftCount(),0);
  assert.equal(await amount(fields.first()),"—");
  // An organizer's seal must survive request cleanup and checkbox events.
  await edit(fields.first(),"1");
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
  assert.deepEqual(await page.evaluate(()=>window.violations),[]);
  assert.deepEqual(problems,[]);
}

// Chromium touch emulation, not a physical Android or WeChat run. Exercise both
// WebView resize behaviours and a partial dialog implementation (no showModal).
async function androidEmployee({page,wechat,fits,stored,draftCount}) {
  if (wechat) await page.addInitScript(()=> {
    Object.defineProperty(HTMLDialogElement.prototype,"showModal",{value:undefined});
  });
  const viewport = page.viewportSize();
  const ime = await page.context().newCDPSession(page);
  const chinese = async (selector,text) => {
    await page.tap(selector);
    await ime.send("Input.imeSetComposition",{text,selectionStart:text.length,selectionEnd:text.length});
    await ime.send("Input.insertText",{text});
    assert.equal(await page.inputValue(selector),text);
  };
  const open = async () => {
    await chinese("#name","测试人员");
    await page.fill("#employee","0012");
    await page.tap("#open");
    await page.waitForSelector("#edit");
  };
  const tapDigit = text => page.locator("#digits").getByText(text,{exact:true}).tap();
  const first = page.locator("#entries .project").first();
  // Newer browsers shrink the visual viewport, older Android WebViews may
  // resize the entire layout. In both modes the task stays editable.
  const keyboard = async shown => {
    if (wechat) {
      await page.setViewportSize(shown ? {width:viewport.width,height:396} : viewport);
    } else {
      await page.evaluate(open => {
        const vp = window.visualViewport;
        if (open) Object.defineProperty(vp,"height",{value:414,configurable:true});
        else delete vp.height;
        vp.dispatchEvent(new Event("resize"));
      },shown);
    }
    await fits();
    assert.equal(await page.isVisible("#digits"),wechat || !shown);
    assert.ok(await page.locator("#finishDay").evaluate(b=>{
      const {top,bottom}=b.getBoundingClientRect();
      return top >= 0 && bottom <= window.visualViewport.height + window.visualViewport.offsetTop + 1;
    }));
  };
  await page.goto(origin + path + "#" + secret);
  assert.ok(await page.evaluate(()=>navigator.maxTouchPoints > 0 && /Android/.test(navigator.userAgent)));
  await open();
  await page.tap("#monthStrip button:last-child");
  assert.match(await page.innerText("#monthLabel"),/2026年12月/);
  await page.tap("#monthStrip button:first-child");
  await first.tap();
  assert.equal(await page.locator("#daySheet").evaluate(d=>d.classList.contains("fallback")),wechat);
  await tapDigit("8");
  await keyboard(true);
  await keyboard(false);
  assert.equal(await page.inputValue("#amount"),"8");
  await page.tap("#cancelDay");
  assert.ok(await page.locator("main").evaluate(el=>!el.inert && !el.hasAttribute("aria-hidden")));

  await page.tap("#splitToggle");
  await page.tap("#splitApply");
  assert.equal(await page.innerText("#dialTotal"),"21");
  await page.tap("#undo");
  assert.equal(await page.innerText("#dialTotal"),"0");
  await page.tap("#changeDeparture");
  await page.fill("#departure","2026-11-23");
  await page.tap("#monthStrip button:last-child");
  assert.ok(await page.isHidden("#splitToggle"));
  await page.tap("#monthStrip button:first-child");
  await page.tap("#addProject");
  await page.tap("#showCustom");
  await page.fill("#customCode","001-test");
  await chinese("#customTitle","测控链路联调");
  await page.tap("#addCustom");
  await page.waitForSelector("#amount");
  await tapDigit(".");
  await tapDigit("2");
  await tapDigit("5");
  await page.tap("#finishDay");
  await page.locator("#entries .fill").first().tap();
  await stored();
  assert.equal(await page.innerText("#dialTotal"),"21");
  assert.equal(await draftCount(),1);
  assert.deepEqual(await page.evaluate(()=>window.violations),[]);
  await page.reload();
  await open();
  assert.match(await page.innerText("#draftStatus"),/已恢复/);
  assert.equal(await page.inputValue("#departure"),"2026-11-23");
  assert.match(await page.locator("#entries .project").last().innerText(),/测控链路联调/);

  // Actual same-document browser back while a value has not been committed.
  await first.tap();
  const depth = await page.evaluate(()=>history.length);
  await page.tap("#nextDay");
  assert.equal(await page.evaluate(()=>history.length),depth);
  assert.ok(await page.evaluate(()=>JSON.stringify(history.state)==='{"hoursSheet":true}'));
  await tapDigit("9");
  await page.goBack();
  await page.waitForSelector("#daySheet",{state:"hidden"});
  assert.ok(page.url() === origin + path + "#" + secret, "Back must not leave the invitation");
  assert.ok(await page.isVisible("#edit"));
  assert.equal(await first.locator(".value b").textContent(),"20.75");
  assert.equal(await page.locator("#entries .project").nth(1).locator(".value b").textContent(),"0");
  assert.ok(await page.locator("main").evaluate(el=>!el.inert && !el.hasAttribute("aria-hidden")));
  await page.tap("#next");
  assert.match(await page.innerText("#totals"),/不在任职期/);
  await page.tap("#review");
  assert.match(await page.innerText("#reason"),/手填/);
  await page.tap("#confirm");
  await page.tap("#send");
  await page.waitForSelector("#done");
  assert.match(await page.innerText("#employmentReview"),/2026-11-23/);
  assert.match(await page.innerText("#details"),/测控链路联调/);
  assert.equal(await draftCount(),0);
  assert.deepEqual(await page.evaluate(()=>window.violations),[]);
}
