// Run the generated templates and Git handoff against the staged Pages site.
// No requests reach the network. See tests/e2e/native-share.cjs for the
// companion test of links copied from a native editor.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const {join, resolve} = require("node:path");
const {chromium} = require("playwright-core");

async function projects() {
    const root = resolve(process.argv[2]);
    const folder = resolve(process.argv[3]);
    const origin = "https://attilathefun.github.io/shaker/";
    const base = origin + "play/";
    const allowed = new Set(fs.readdirSync(join(root,"play")).map(name => "play/"+name));
    const pin = JSON.parse(fs.readFileSync(join(root,"play/ftls.json"),"utf8"));
    assert.match(pin.reactorSHA256,/^[a-f0-9]{64}$/);
    const wasm = "runtime/ftls/"+pin.reactorSHA256+"/ftls.wasm";
    allowed.add(wasm);
    const errors = [];
    const browser = await chromium.launch({executablePath:process.env.CHROMIUM});
    try {
        const context = await browser.newContext({
            viewport:{width:390,height:844},isMobile:true,hasTouch:true,serviceWorkers:"block"
        });
        await context.route("**/*", route => {
            const request = route.request(), url = request.url();
            const asset = url === base ? "play/index.html" : url.slice(origin.length);
            if (!url.startsWith(origin) || !allowed.has(asset) || request.method() !== "GET" ||
                request.headers().authorization || request.headers().cookie) {
                errors.push("Unexpected request to "+new URL(url).origin);
                return route.abort();
            }
            return route.fulfill({path:join(root,asset)});
        });
        async function open(url) {
            assert(url.startsWith(base));
            const page = await context.newPage();
            page.on("pageerror", e => errors.push(e.message));
            page.setDefaultTimeout(10000);
            await page.goto(url);
            await page.waitForFunction(() => performance.getEntriesByName("shaker:ready").length);
            assert.deepEqual(errors,[]);
            return page;
        }
        const page = await open(base);
        await templates(page,folder);
        await page.close();
        // The package supplies its own @main, so use the view without its app wrapper.
        const source = fs.readFileSync(join(__dirname,"../../shared/sample_sources/Counter.swift"),"utf8");
        await require("./GitHandoff.cjs")(base,open,source);
        assert.deepEqual(errors,[]);
    } finally { await browser.close(); }
}

projects().catch(error => { console.error(error); process.exitCode = 1; });

// This directory is the output of //web/shaker_web_application:templates.
// Exercise the exact files seeded by Shaker, including each @main wrapper.
async function templates(page,folder) {
    const expected=require("./Templates.json");
    const files=fs.readdirSync(folder).filter(name=>name.endsWith(".swift")).sort();
    assert.deepEqual(files,Object.keys(expected).sort());
    const input=files.map(name=>[name,fs.readFileSync(require("node:path").join(folder,name),"utf8")]);
    const results=await page.evaluate(async input=>{
        const {Player}=await import("./runtime.js");
        const player=new Player();
        const results={};
        try {
            const counter=input.find(([name])=>name==="Counter.swift")[1];
            let sample=await player.build(counter);
            results["Counter.swift"]=sample.screen;
            let count=0;
            async function tap() {
                const {id,action}=sample.tree.bindings[0];
                sample=await player.tap(sample,id,action);
                const value=sample.state.find(s=>s.key==="count").value;
                if (value!==BigInt(++count)) throw Error("Lost Counter state between template checks");
            }
            await tap();
            for (const [name,source] of input) {
                if (name==="Counter.swift") continue;
                try {
                    const next=await player.build(source,{reset:true});
                    results[name]=next.screen;
                } catch (error) {
                    const match=/^Input\.swift:\d+:\d+: error: (.+)$/.exec(error.message);
                    if (!match) throw error;
                    results[name]=match[1];
                    await tap();
                    continue;
                }
                sample=await player.build(counter,{reset:true});
                count=0;
                await tap();
            }
            return results;
        } finally { player.close(); }
    },input);
    assert.deepEqual(results,expected);
    console.log("Checked",files.length,"seeded projects with FTLS and retained Counter across rejected builds");
}
