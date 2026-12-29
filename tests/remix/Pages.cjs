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
        await page.tap("#start");
        await score(page,"01");
        await page.tap("#remix");
        const original = await page.inputValue("#code");
        const edited = original.replace("return 92","return 240");
        await page.fill("#code",edited);
        await page.tap("#run");
        await page.waitForSelector("#editor[hidden]",{state:"attached"});
        assert.equal(await page.textContent("#score"),"01");
        await score(page,"02");
        await page.tap("#share");
        await page.tap("#site summary");
        const link = await page.inputValue("#link");
        assert(link.startsWith(base+"#swift="));
        const [download] = await Promise.all([page.waitForEvent("download"),page.tap("#offline")]);
        assert.equal(download.suggestedFilename(),"Slalom.html");
        const recipient = await context.newPage();
        await recipient.goto(link);
        await recipient.tap("#start");
        await score(recipient,"02");
        assert.equal(await recipient.inputValue("#code"),edited);
        await page.reload();
        await page.waitForSelector("#share:enabled");
        assert.equal(await page.inputValue("#code"),original);
        assert.equal(seen.size,14);
        assert.deepEqual(unexpected,[]);
        console.log("All 14 Pages files loaded, Slalom retained score, recipient reached gate 2, original intact");
    } finally { await browser.close(); }
}
pages(process.argv[2]).catch(e=>{console.error(e);process.exitCode=1;});
