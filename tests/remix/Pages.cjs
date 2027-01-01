// Mock the exact Pages paths from the verified Bazel directory. No
// publication, authentication or connections to other sites.
const {chromium} = require("playwright-core");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");

async function pages(root) {
    const prefix = "https://attilathefun.github.io/shaker/";
    const base = prefix+"play/";
    const types = {".html":"text/html",".js":"text/javascript",".css":"text/css",
        ".json":"application/json",".wasm":"application/wasm"};
    const files = new Map();
    const retained = ["068", "069"].map(release => {
        const pin = path.join(__dirname, "../../tools/shaker_game/ftls-" + release + ".json");
        return {pin, hash: JSON.parse(fs.readFileSync(pin)).reactorSHA256};
    });
    const current = JSON.parse(fs.readFileSync(path.join(root,"play/ftls.json"))).reactorSHA256;
    const runtime = digest => prefix+"runtime/ftls/"+digest+"/ftls.wasm";
    assert.equal(new Set([current, ...retained.map(entry => entry.hash)]).size, 3);
    const manifest = fs.readFileSync(path.join(__dirname,"../../tools/shaker_game/pages.sha256"),"utf8");
    for (const line of manifest.trim().split("\n")) {
        const name = line.split("  ")[1];
        files.set(prefix+name, path.join(root,name));
    }
    const browser = await chromium.launch({executablePath:process.env.CHROMIUM});
    try {
        const context = await browser.newContext({viewport:{width:390,height:844},isMobile:true,hasTouch:true});
        const unexpected = [], seen = new Set();
        context.setDefaultTimeout(8000);
        await context.route("**/*",route=>{
            const url = route.request().url();
            const key = url===base ? base+"index.html" : url;
            const file = files.get(key);
            if (!file) { unexpected.push(url); return route.abort(); }
            seen.add(key);
            return route.fulfill({path:file, contentType:types[path.extname(file)] || "text/plain"});
        });
        const page = await context.newPage();
        await page.goto(base);
        const score = (p,value)=>p.waitForFunction(n=>document.getElementById("score").textContent===n,value);
        const claps = (p,n)=>p.waitForFunction(value=>document.querySelector("#screen").innerText.includes("Claps: "+value),n);
        await page.tap("#screen button");
        await claps(page,1);
        await page.tap("#remix");
        const original = await page.inputValue("#code");
        const edited = original.replace("claps += 1","claps += 5");
        await page.fill("#code",edited);
        await page.tap("#run");
        await page.waitForSelector("#editor[hidden]",{state:"attached"});
        await claps(page,1);
        await page.tap("#screen button");
        await claps(page,6);
        await page.tap("#share");
        await page.tap("#site summary");
        const link = await page.inputValue("#link");
        assert(link.startsWith(base+"#swift="));
        const [download] = await Promise.all([page.waitForEvent("download"),page.tap("#offline")]);
        assert.equal(download.suggestedFilename(),"Applause.html");
        const recipient = await context.newPage();
        await recipient.goto(link);
        await recipient.tap("#screen button");
        await claps(recipient,5);
        assert.equal(await recipient.inputValue("#code"),edited);
        await page.reload();
        await page.waitForSelector("#share:enabled");
        assert.equal(await page.inputValue("#code"),original);
        assert.equal(seen.size,14);
        assert(seen.has(runtime(current)));
        for (const {hash} of retained) assert(!seen.has(runtime(hash)));
        assert.deepEqual(unexpected,[]);
        console.log("Current runtime loaded, the edit kept its state, and the recipient started a new copy");

        // An existing hosted ZIP keeps its own ftls.json. Use a fresh
        // browser context and a separate origin, as a recipient would.
        for (const {pin: retainedPin, hash: previous} of retained) {
            const saved = await browser.newContext({viewport:{width:390,height:844},isMobile:true,hasTouch:true});
            saved.setDefaultTimeout(8000);
            const exported = "https://saved.example.org/slalom/";
            const fetched = [];
            await saved.route("**/*",route=>{
                const url = route.request().url();
                if (url===runtime(previous)) {
                    fetched.push(url);
                    return route.fulfill({path:files.get(url),contentType:"application/wasm",
                        headers:{"Access-Control-Allow-Origin":"*"}});
                }
                if (url.startsWith(exported)) {
                    const name=url.slice(exported.length)||"index.html";
                    const file=name==="ftls.json" ? retainedPin : name==="Main.swift" ?
                        path.join(__dirname,"fixtures/Slalom/Main.swift") : files.get(base+name);
                    if (file) return route.fulfill({path:file,contentType:types[path.extname(file)]||"text/plain"});
                }
                unexpected.push(url);
                return route.abort();
            });
            const legacy=await saved.newPage();
            await legacy.goto(exported);
            await legacy.tap("#start");
            await score(legacy,"01");
            assert.deepEqual(fetched,[runtime(previous)]);
            assert.deepEqual(unexpected,[]);
            console.log("Previous hosted pin loaded from the new Pages directory and reached gate 1");
            await saved.close();
        }
    } finally { await browser.close(); }
}
pages(process.argv[2]).catch(e=>{console.error(e);process.exitCode=1;});
