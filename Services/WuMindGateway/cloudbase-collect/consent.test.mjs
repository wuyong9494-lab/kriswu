import assert from "node:assert/strict";
import {test} from "node:test";
import {createRequire} from "node:module";
import {createCipheriv,createHash,randomBytes} from "node:crypto";
import {runInNewContext} from "node:vm";
import {formPage} from "./bridge.mjs";
import {processHours} from "./storage.mjs";

const origin="https://invites.invalid";
const task=randomBytes(16).toString("hex");
const fragment=randomBytes(32).toString("hex");
const path="/collect/"+task;
const here=origin+path;
const page=await (await formPage(origin)).text();
const client=page.match(/<script nonce="[^"]+">([\s\S]+?)<\/script>/)[1];
const proof=createHash("sha256").update("proof:"+fragment+":试填员:0008").digest("hex");

function run({previous=here+"#"+fragment,referrer=here,hash="",legacy=false,
  type="navigate",count=2,opener=null,blocked=false,already=false}={}) {
  const events={},elements={},written=[],requests=[];
  let back=0;
  const getElementById=k=>elements[k]??={disabled:true,focus(){},reset(){},scrollIntoView(){}};
  const location=new URL(here+hash);
  const currentEntry={index:1,url:location.href};
  const history={length:count,state:null,back(){back++;},
    replaceState(state,_,part){assert.equal(state,null);location.hash=part;}};
  const navigation=legacy?undefined:{currentEntry,entries:()=>[{index:0,url:previous},currentEntry]};
  const window={history,navigation,opener,crypto,TextEncoder,AbortController,
    addEventListener(k,v){events[k]=v;},removeEventListener(k){delete events[k];},setTimeout(){}};
  window.top=window;
  const storage={getItem(k){if(blocked)throw Error();return already?String(Date.now()+50000):(written.find(pair=>pair[0]===k)?.[1]??null);},
    setItem(k,v){written.push([k,v]);},removeItem(){}};
  runInNewContext(client,{document:{referrer,getElementById},URL,crypto,location,window,history,
    localStorage:storage,sessionStorage:storage,TextEncoder,AbortController,setTimeout,clearTimeout,
    performance:{getEntriesByType:()=>[{type}]},navigator:{userAgent:"iPhone MicroMessenger"},
    fetch:async(url,opts)=>{requests.push({url,body:JSON.parse(opts.body)});return Response.json({error:"模拟"},{status:403});}});
  getElementById("name");getElementById("employee");
  return {elements,events,location,written,requests,back};
}

test("consent restores only the preceding same-task fragment without sending it",async()=>{
  for (const suffix of ["","?from=groupmessage&isappinstalled=0#wechat_redirect","#wechat_redirect"]) {
    const {elements,location,written,requests,back}=run({previous:here+"#"+fragment+suffix});
    assert.equal(back,0);
    assert.equal(elements.login.hidden,false);
    assert.equal(elements.restore.hidden,true);
    assert.ok(location.hash==="#"+fragment);
    assert.equal(written.length+requests.length,0);
    elements.name.value="试填员";elements.employee.value="0008";
    await elements.identity.onsubmit({preventDefault(){}});
    assert.equal(requests.length,1);
    assert.ok(requests[0].body.proof===proof);
    assert.ok(!JSON.stringify([written,requests]).includes(fragment));
  }
});
test("different task, foreign tab, malformed fragment and query tokens cannot restore access",()=>{
  for(const args of [
    {previous:here.replace(task,"b".repeat(32))+"#"+fragment},
    {previous:here.replace(origin,"https://other.invalid")+"#"+fragment},
    {previous:here+"?from=groupmessage#"+fragment},{previous:here+"?invite="+fragment},
    {previous:here+"#"+fragment+"?from=bad"},{previous:here},{previous:undefined,hash:"#broken"},
    {referrer:"https://outside.invalid/"}
  ]) {
    const result=run(args);
    assert.equal(result.elements.restore.hidden,false);
    assert.equal(result.elements.login.hidden,true);
    assert.equal(result.requests.length+result.written.length+result.back,0);
  }
});
test("legacy self-navigation has a single guarded attempt and accepts delayed WebView fragments",()=>{
  const result=run({legacy:true});
  assert.equal(result.back,1);
  assert.equal(result.written.length,1);
  assert.ok(!JSON.stringify(result.written).includes(fragment));
  result.location.hash="#"+fragment;
  result.events.hashchange();
  assert.equal(result.elements.login.hidden,false);
  assert.equal(result.elements.restore.hidden,true);
  for (const args of [{referrer:""},{referrer:here+"/other"},{referrer:"https://outside.invalid/"},
    {type:"back_forward"},{type:"reload"},{count:1},{opener:{}},{blocked:true},{already:true}]) {
    const fallback=run({legacy:true,...args});
    assert.equal(fallback.back,0);
    assert.equal(fallback.elements.restore.hidden,false);
    assert.equal(fallback.requests.length+fallback.written.length,0);
  }
});

// A simulated task that lives only in memory. Exercise the real browser
// decryption, identity proof, submission and receipt paths after confirmation.
async function synthetic() {
  const iv=randomBytes(12);
  const key=createHash("sha256").update("key:"+fragment+":试填员:0008").digest();
  const cipher=createCipheriv("aes-256-gcm",key,iv);
  const rows=[{code:"D1",title:"模拟项目",start:"",end:""}];
  const box=Buffer.concat([iv,cipher.update(JSON.stringify(rows)),cipher.final(),cipher.getAuthTag()]).toString("base64");
  let current;
  const store={read:async()=>structuredClone(current),write:async(_,row)=>{current=row;return true;}};
  const initial=await processHours(store,"create",{id:task,deadline:Math.floor(Date.now()/1000)+3600,
    members:[{ref:randomBytes(16).toString("hex"),count:1,proof,box}],months:[{key:"2026-12",days:23}]},
    randomBytes(32).toString("hex"));
  assert.equal(initial.status,200);
  return store;
}

const profiles=[
  ["webkit",process.env.HOURS_WEBKIT,"iPhone; CPU iPhone OS 18_6 like Mac OS X"],
  ["chromium",process.env.HOURS_CHROMIUM,"Linux; Android 14; Mobile"]
];
for(const [engine,executablePath,os] of profiles) {
  test(engine+" WeChat profile: one confirmation from QR and group link, including older engines",
    {skip:!executablePath,timeout:60000},async t=>{
      const browser=await createRequire(import.meta.url)("playwright")[engine].launch({executablePath});
      t.after(()=>browser.close());
      for(const legacy of [false,true])for(const group of [false,true]){
        const mobile=await browser.newPage({viewport:{width:390,height:844},isMobile:true,hasTouch:true,
          userAgent:"Mozilla/5.0 ("+os+") AppleWebKit/605.1.15 Mobile MicroMessenger/8.0.68"});
        mobile.setDefaultTimeout(5500);
        if(legacy)await mobile.addInitScript(()=>Object.defineProperty(window,"navigation",{value:undefined}));
        const store=await synthetic();
        let prompted=false,opened=0,post=0,submits=0,leak=false;
        const errors=[];
        mobile.on("pageerror",err=>errors.push(err.name));
        const address=here+(group?"?from=groupmessage&isappinstalled=0":"");
        await mobile.route("**/*",async route=>{
          const request=route.request(),url=new URL(request.url());
          if(request.url().split("#")[0].includes(fragment) || JSON.stringify(request.headers()).includes(fragment)
              || request.postData()?.includes(fragment) || url.origin!==origin) leak=true;
          if(url.pathname===path && !prompted) {
            prompted=true;
            return route.fulfill({status:404,contentType:"text/html;charset=utf-8",headers:{"Cache-Control":"no-store"},
              body:'<!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><button style="margin:60px;padding:20px" id="confirm">确定访问</button><script>document.querySelector("#confirm").onclick=()=>location.href=location.pathname+location.search;</script>'});
          }
          if(url.pathname===path){
            opened++;
            const response=await formPage(origin);
            return route.fulfill({body:await response.text(),headers:Object.fromEntries(response.headers)});
          }
          if(["/collect/form","/collect/submit"].includes(url.pathname)){
            assert.ok(request.postDataJSON().proof===proof);
            const action=url.pathname.split("/").pop();
            if(action==="form")post++;else submits++;
            const reply=await processHours(store,action,request.postDataJSON());
            return route.fulfill({status:reply.status,json:await reply.json()});
          }
          return route.fulfill({status:204});
        });
        await mobile.goto(address+"#"+fragment+(group?"#wechat_redirect":""),{waitUntil:"domcontentloaded"});
        await mobile.tap("#confirm");
        await mobile.waitForSelector("#name:visible");
        assert.equal(await mobile.isVisible("#restore"),false);
        assert.ok(opened>=1 && opened<=2);
        assert.equal(post,0);
        const enter=async()=>{
          await mobile.fill("#name","试填员");await mobile.fill("#employee","0008");await mobile.tap("#open");
        };
        await enter();
        await mobile.locator("#entries .fill").first().tap();
        assert.equal(await mobile.innerText("#dialTotal"),"23");
        await mobile.tap("#review");
        if(await mobile.isVisible("#agreement"))await mobile.tap("#confirm");
        await mobile.tap("#send");
        await mobile.waitForSelector("#done:visible");
        assert.equal(post,1);assert.equal(submits,1);
        await mobile.reload({waitUntil:"domcontentloaded"});
        await enter();await mobile.waitForSelector("#done:visible");
        assert.equal(post,2);assert.equal(submits,1);
        assert.equal(leak,false);assert.deepEqual(errors,[]);
        assert.ok(!await mobile.evaluate(x=>JSON.stringify([sessionStorage,localStorage,history.state]).includes(x),fragment));
        await mobile.close();
      }
    });
}
