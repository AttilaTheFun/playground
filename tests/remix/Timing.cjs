// Run independently of the functional checks. Alternate which project
// populates a new Chromium context so each is also measured as a second load.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const {gzipSync} = require("node:zlib");

module.exports = async function timing(browser,base,served) {
    const pairs=Number(process.env.SHAKER_TIMING);
    assert(Number.isSafeInteger(pairs) && pairs>=1 && pairs<=50);
    const counter=fs.readFileSync(process.env.COUNTER,"utf8");
    const link="#swift="+gzipSync(counter).toString("base64url");
    const records=[];
    const median=values=>{
        const sorted=values.toSorted((a,b)=>a-b), i=sorted.length>>1;
        return (sorted[i]+sorted[(sorted.length-1)>>1])/2;
    };
    for (let i=0;i<2*pairs;i++) {
        const context=await browser.newContext({viewport:{width:390,height:844},isMobile:true,hasTouch:true});
        try {
            for (const cold of [true,false]) {
                const game=cold===(i%2===0);
                const project=game?"Slalom":"Counter";
                const page=await context.newPage();
                page.setDefaultTimeout(8000);
                await page.addInitScript(game=>{
                    // Respond to the actual build mark within the page. Don't
                    // count Playwright round trips as time to first input.
                    let origin=0;
                    window.editCounter=()=>{
                        document.querySelector("#remix").click();
                        const code=document.querySelector("#code");
                        code.value=code.value.replace("count += 1","count += 3");
                        code.dispatchEvent(new Event("input"));
                        origin=performance.now();
                        document.querySelector("#run").click();
                    };
                    window.timings=[];
                    new PerformanceObserver(list=>{
                        for (const mark of list.getEntriesByName("shaker:ready")) {
                            const compile=Number(document.querySelector("#build").textContent.match(/([\d.]+) ms/)[1]);
                            const button=document.querySelector(game?"#start":"#screen button");
                            const observed=new MutationObserver(()=>{
                                const changed=game ? !document.querySelector("#hud").hidden :
                                    document.querySelector("#screen").textContent.includes(origin?"Tapped 4 times":"Tapped 1 times");
                                if (!changed) return;
                                observed.disconnect();
                                window.timings.push({compile,ready:mark.startTime-origin,handled:performance.now()-origin});
                            });
                            observed.observe(document.querySelector("#play"),{subtree:true,attributes:true,childList:true});
                            button.click();
                        }
                    }).observe({type:"mark"});
                },game);
                served.length=0;
                await page.goto(base+(game?"":link));
                await page.waitForFunction(()=>window.timings.length===1);
                const save=async mode=>{
                    const sample=await page.evaluate(()=>window.timings.at(-1));
                    const compiler=served.filter(f=>f.name==="ftls.wasm");
                    assert.equal(compiler.length,mode==="cold"?1:0);
                    assert(sample.handled>=sample.ready && sample.ready>=sample.compile);
                    records.push({project,mode,round:i,...sample,bytes:served.reduce((n,f)=>n+f.bytes,0)});
                };
                await save(cold?"cold":"cached");
                if (!game) {
                    served.length=0;
                    await page.evaluate(()=>window.editCounter());
                    await page.waitForFunction(()=>window.timings.length===2);
                    await save("edit");
                }
                await page.close();
            }
        } finally { await context.close(); }
    }
    const summary=[];
    for (const project of ["Slalom","Counter"]) for (const mode of ["cold","cached","edit"]) {
        const trials=records.filter(s=>s.project===project && s.mode===mode);
        if (!trials.length) continue;
        const row={project,mode,n:trials.length};
        for (const key of ["compile","ready","handled","bytes"])
            row[key]=Number(median(trials.map(t=>t[key])).toFixed(1));
        summary.push(row);
    }
    console.log(JSON.stringify({chromium:browser.version(),counterFragmentBytes:link.length,summary,records}));
};
