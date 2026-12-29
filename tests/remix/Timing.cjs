// Run independently of the functional checks. Alternate which project
// populates a new Chromium context so each is also measured as a second load.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const {gzipSync} = require("node:zlib");

module.exports = async function timing(browser,base,served) {
    const pairs=Number(process.env.SHAKER_TIMING);
    assert(Number.isSafeInteger(pairs) && pairs>=1 && pairs<=50);
    const pause=Number(process.env.SHAKER_EDIT_PAUSE_MS??0);
    assert(Number.isSafeInteger(pause) && pause>=0 && pause<=10000);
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
            // Also time a minimal trusted JS implementation of the same tap.
            // Give it a distinct URL. Only the second visit can hit its cache.
            const visits=[[true,false],[false,false]];
            if (i%2===0) visits.push([true,true],[false,true]);
            for (const [cold,reference] of visits) {
                const game=!reference && cold===(i%2===0);
                const project=reference?"Counter JS":game?"Slalom":"Counter";
                const page=await context.newPage();
                page.setDefaultTimeout(8000);
                await page.addInitScript(({game,reference})=>{
                    // Respond to the actual build mark within the page. Don't
                    // count Playwright round trips as time to first input.
                    let origin=0;
                    window.editCounter=async delay=>{
                        document.querySelector("#remix").click();
                        const code=document.querySelector("#code");
                        code.value=code.value.replace("count += 1","count += 3");
                        code.dispatchEvent(new Event("input"));
                        if (delay) await new Promise(resolve=>setTimeout(resolve,delay));
                        origin=performance.now();
                        document.querySelector("#run").click();
                    };
                    window.timings=[];
                    new PerformanceObserver(list=>{
                        for (const mark of list.getEntriesByName("shaker:ready")) {
                            const compile=reference?null:Number(document.querySelector("#build").textContent.match(/([\d.]+) ms/)[1]);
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
                },{game,reference});
                served.length=0;
                await page.goto(base+(reference?"Counter.html":game?"":link));
                await page.waitForFunction(()=>window.timings.length===1);
                const save=async mode=>{
                    const sample=await page.evaluate(()=>window.timings.at(-1));
                    const compiler=served.filter(f=>f.name==="ftls.wasm");
                    assert.equal(compiler.length,!reference && mode==="cold"?1:0);
                    if (reference) assert.deepEqual(served.map(f=>f.name),cold?["Counter.html"]:[]);
                    assert(sample.handled>=sample.ready && (reference || sample.ready>=sample.compile));
                    records.push({project,mode,round:i,...sample,bytes:served.reduce((n,f)=>n+f.bytes,0)});
                };
                await save(cold?"cold":"cached");
                if (!game && !reference) {
                    served.length=0;
                    await page.evaluate(ms=>window.editCounter(ms),pause);
                    await page.waitForFunction(()=>window.timings.length===2);
                    await save("edit");
                }
                await page.close();
            }
        } finally { await context.close(); }
    }
    const summary=[];
    for (const project of ["Slalom","Counter","Counter JS"]) for (const mode of ["cold","cached","edit"]) {
        const trials=records.filter(s=>s.project===project && s.mode===mode);
        if (!trials.length) continue;
        const row={project,mode,n:trials.length};
        for (const key of ["compile","ready","handled","bytes"])
            row[key]=trials[0][key]===null?null:Number(median(trials.map(t=>t[key])).toFixed(1));
        summary.push(row);
    }
    console.log(JSON.stringify({chromium:browser.version(),editPauseMs:pause,counterFragmentBytes:link.length,summary,records}));
};
