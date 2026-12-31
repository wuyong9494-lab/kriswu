import {mkdir,writeFile,copyFile} from "node:fs/promises";
import {join,resolve} from "node:path";
import {formPage} from "./bridge.mjs";
const [out,envId,domain,operation,...other]=process.argv.slice(2);
const withTools=operation==="--department-tools-trial";
if (other.length || (operation!==undefined && !withTools)) throw Error("Unexpected build option");
if (withTools && (envId!=="causal-kiwi-d1gnar819bb5e9a9b" ||
    domain!==envId+"-1302433079.ap-shanghai.app.tcloudbase.com"))
  throw Error("Department tools require the dedicated Shanghai trial");
if(!out || !/^[a-z0-9-]{5,60}$/.test(envId) || !domain?.startsWith(envId+"-") ||
  !/^\d+\.ap-shanghai\.app\.tcloudbase\.com$/.test(domain.slice(envId.length+1))) throw Error("Expected Shanghai CloudBase Testing domain");
const origin="https://"+domain;
await formPage(origin);
const name="hours-wx-collect", root=resolve(out);
const dir=join(root,"functions",name);
await mkdir(root,{mode:0o700});
await mkdir(join(dir,"src"),{recursive:true});
await mkdir(join(dir,"cloudbase-collect"));
await copyFile(new URL("bridge.mjs",import.meta.url),join(dir,"cloudbase-collect","bridge.mjs"));
await copyFile(new URL("storage.mjs",import.meta.url),join(dir,"cloudbase-collect","storage.mjs"));
for(const s of ["tools.mjs","tools-page.mjs"])
  await copyFile(new URL(s,import.meta.url),join(dir,"cloudbase-collect",s));
for(const s of ["duty-hours.js","duty-hours-web.js","duty-hours-cover.js"])
  await copyFile(new URL("../src/"+s,import.meta.url),join(dir,"src",s));
await writeFile(join(dir,"package.json"),JSON.stringify({type:"module",private:true}));
await writeFile(join(dir,"index.mjs"),[
  'import {cloudStorage} from "./cloudbase-collect/storage.mjs";',
  'import {cloudTools} from "./cloudbase-collect/tools.mjs";',
  'import {server} from "./cloudbase-collect/bridge.mjs";',
  'if(process.env.HOURS_TRANSPORT!=="testing-v1" || process.env.TCB_ENV!=='+JSON.stringify(envId)+') throw Error("Testing environment mismatch");',
  'const store=cloudStorage({envId:process.env.TCB_ENV,apiKey:process.env.CLOUDBASE_APIKEY});',
  'const tools=process.env.DEPARTMENT_TOOLS==="testing-v1"?cloudTools({envId:process.env.TCB_ENV,apiKey:process.env.CLOUDBASE_APIKEY}):undefined;',
  'server({store,tools,issuer:process.env.HOURS_ISSUER,origin:' +JSON.stringify(origin)+'}).listen(9000,"0.0.0.0");'
].join("\n"));
// Code-only upgrades leave service credentials on CloudBase. A platform
// override, including an empty value, can disable this trial integration.
const bootstrap=['#!/bin/bash','set -eu','cd "$(dirname "$0")"'];
if(withTools) bootstrap.push(
  'if [[ -z "${DEPARTMENT_TOOLS+x}" && "$TCB_ENV" == "'+envId+'" && "$HOURS_TRANSPORT" == "testing-v1" ]]; then',
  '  export DEPARTMENT_TOOLS=testing-v1',
  'fi'
);
bootstrap.push('exec node index.mjs','');
await writeFile(join(dir,"scf_bootstrap"),bootstrap.join("\n"),{mode:0o755});
await writeFile(join(root,"cloudbaserc.json"),JSON.stringify({
  envId,functionRoot:"./functions",functions:[withTools ? {name,type:"HTTP",runtime:"Nodejs24.14",installDependency:false} : {
    name,type:"HTTP",runtime:"Nodejs24.14",timeout:15,memorySize:1024,
    envVariables:{HOURS_TRANSPORT:"testing-v1",
      HOURS_ISSUER:"{{env.HOURS_PUBLIC_ISSUER}}",CLOUDBASE_APIKEY:"{{env.HOURS_SERVICE_INJECTION}}"},installDependency:false,description:"微信工时 · 独立测试填报入口"
  }]
},null,2));
