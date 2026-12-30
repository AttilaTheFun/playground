const assert=require("node:assert/strict");
const fs=require("node:fs");
const os=require("node:os");
const path=require("node:path");
const {pathToFileURL}=require("node:url");
const {execFileSync}=require("node:child_process");

module.exports=async function offline(browser,origin,original,counter) {
    const dir=fs.mkdtempSync(path.join(os.tmpdir(),"shaker-local-"));
    const requests=[], errors=[];
    async function save(page,button,name) {
        const [download]=await Promise.all([page.waitForEvent("download"),page.click(button)]);
        assert.equal(download.suggestedFilename(),name);
        const file=path.join(dir,name);
        await download.saveAs(file);
        return file;
    }
    async function open(file) {
        const page=await browser.newPage({viewport:{width:390,height:844},hasTouch:true,isMobile:true});
        page.setDefaultTimeout(8000);
        await page.context().setOffline(true);
        page.on("request",r=>{
            if (/^https?:/.test(r.url())) requests.push(r.url());
        });
        page.on("pageerror",e=>errors.push(e.message));
        await page.goto(pathToFileURL(file).href);
        await page.waitForFunction(()=>document.querySelector("#share:enabled") ||
            !document.getElementById("error").hidden);
        assert.equal(await page.innerText("#reason"),"");
        assert.equal(await page.locator('iframe[sandbox="allow-scripts"]').count(),2);
        return page;
    }
    async function share(page) {
        await page.tap("#share");
        await page.waitForSelector("#sharing[open]");
        assert(await page.isHidden("#copy"));
        assert(await page.isHidden("#send"));
        assert.equal(await page.inputValue("#link"),"");
        assert(await page.isVisible("#offline"));
        assert(await page.isHidden("#online"));
    }
    try {
        const source=await browser.newPage();
        source.setDefaultTimeout(8000);
        await source.goto(origin);
        await source.click("#remix");
        const marker="OFFLINE_FIXTURE_51</script><img src=/unexpected>";
        const game=original.replace("return 92","return 240")+"\n// "+marker;
        await source.fill("#code",game);
        await source.click("#run");
        await source.waitForSelector("#editor[hidden]",{state:"attached"});
        await source.click("#share");
        await source.click("#site summary");
        await source.fill("#projectName","Powder Day");
        const file=await save(source,"#offline","Powder-Day.html");
        await source.close();
        assert(!fs.readFileSync(file,"utf8").includes(marker));
        const first=await open(file);
        assert.equal(await first.inputValue("#code"),game);
        assert.equal(await first.locator("img").count(),0);
        await first.tap("#start");
        await first.waitForFunction(()=>document.querySelector("#score").textContent==="02");
        await first.tap("#remix");
        await first.fill("#code","func broken(");
        await first.tap("#run");
        await first.waitForSelector("#error:visible");
        assert.match(await first.innerText("#build"),/retained/);
        await first.fill("#code",counter);
        await first.tap("#run");
        await first.tap("#screen button");
        await first.getByText("Tapped 1 times").waitFor();
        await share(first);
        await first.fill("#projectName","Counter");
        const next=await save(first,"#offline","Counter.html");
        await first.close();
        const second=await open(next);
        assert.equal(await second.inputValue("#code"),counter);
        assert.equal(await second.evaluate(()=>new TextDecoder().decode(window.shakerFile("Main.swift"))),counter);
        await second.tap("#screen button");
        await second.getByText("Tapped 1 times").waitFor();
        await share(second);
        const zip=await save(second,"#download","Counter.zip");
        await second.close();
        const get=name=>execFileSync("unzip",["-p",zip,name],{maxBuffer:32*1024*1024});
        assert.equal(get("Main.swift").toString(),counter);
        assert.match(get("index.html").toString(),/data-runtime="local"/);
        for (const name of ["ftls.wasm","LICENSE","Swift-LICENSE.txt", "WASI-LICENSES.txt","FTLS-LICENSE.txt"])
            assert(get(name).equals(fs.readFileSync(path.join(process.argv[2],name))),name);
        for (const name of ["project.json","index.html","player.js","site.js","snapshot.js","runtime.js"]) {
            const text=get(name).toString();
            assert(!text.includes(dir) && !text.includes(marker));
        }
        assert.deepEqual(requests,[]);
        assert.deepEqual(errors,[]);
        console.log("Offline HTML",fs.statSync(file).size,"bytes, game → edit → Counter → HTML and ZIP passed");
    } finally { fs.rmSync(dir,{recursive:true,force:true}); }
};
