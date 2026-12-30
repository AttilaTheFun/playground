// All requests stay on the loopback fixture. None of these strings should
// become document nodes, script, paths or cross-project storage lookups.
const assert = require("node:assert/strict");
const {gzipSync} = require("node:zlib");

module.exports = async function untrusted(browser,base,game,counter) {
    const context = await browser.newContext({viewport:{width:390,height:844},hasTouch:true,isMobile:true});
    const requests = [], errors = [];
    try {
        await context.route("**/*",route=>{
            const url = route.request().url();
            if (url.startsWith(base) || url.startsWith("blob:")) return route.continue();
            requests.push(url);
            return route.abort();
        });
        await context.addInitScript(()=>{
            if (top !== window) return;
            window.reads = [];
            for (const key of ["localStorage","sessionStorage","indexedDB","caches"]) {
                Object.defineProperty(window,key,{get(){reads.push(key);throw Error("Storage unavailable");}});
            }
            Object.defineProperty(document,"cookie",{get(){reads.push("cookie");return "";}});
        });
        const link = source => "#swift="+gzipSync(source).toString("base64url");
        async function visit(hash) {
            const page = await context.newPage();
            page.setDefaultTimeout(8000);
            page.on("pageerror",e=>errors.push(e.message));
            await page.goto(base+hash);
            return page;
        }
        async function inert(page) {
            assert.equal(await page.locator("img,svg[data-test],script:not([src])").count(),0);
            assert.deepEqual(await page.evaluate(()=>[window.ran===true,...window.reads]),[false]);
        }
        for (const [hash,reason,frames=0] of [
            ["#swift="+"a".repeat(90001),/size limit/],
            ["#v=1&swift="+"a".repeat(90001),/size limit/],
            ["#v=1",/one project/],
            ["#v=1&gist=abcde/latest",/pinned revision/],
            [link(counter)+"&v=1&gist=abcde/latest",/one project/],
            [link(counter)+"&v=1&%76=1",/one link version/],
            [link(counter)+"&v=",/cannot open this link version/],
            ["#v=2&swift=invalid",/cannot open this link version/],
            ["#v=2&gist=abcde/"+"a".repeat(40),/cannot open this link version/],
            [link(" ".repeat(65537)),/size limit/],
            [link(counter)+"&gist=abcde/latest",/one project/],
            [link(game.replace("return 92","while true {}\nreturn 92")),/512 steps/,1]
        ]) {
            const page = await visit(hash);
            await page.waitForSelector("#error:visible");
            assert.match(await page.innerText("#reason"),reason);
            assert(await page.isDisabled("#share"));
            assert.equal(await page.locator("iframe").count(),frames);
            await inert(page);
            await page.close();
        }
        const text = "<script>window.ran=true</script><img src=/unexpected>";
        const source = counter.replace("Hello from Isomer!",text);
        const page = await visit(link(source));
        await page.getByText(text,{exact:true}).waitFor();
        assert.equal(await page.inputValue("#code"),source);
        await page.tap("#source");
        const name = "<img src=x onerror=window.ran=true>";
        const file = {name:name+".swift",mimeType:"text/plain",buffer:Buffer.from(source)};
        // An OS error can contain arbitrary text, including the name of a file.
        await page.evaluate(message=>{
            const read = File.prototype.arrayBuffer;
            File.prototype.arrayBuffer = async function() {
                File.prototype.arrayBuffer = read;
                throw Error(message);
            };
        },text);
        await page.setInputFiles("#file",file);
        await page.waitForSelector("#error:visible");
        assert.equal(await page.textContent("#reason"),text);
        await inert(page);
        await page.setInputFiles("#file",file);
        await page.tap("#run");
        await page.waitForSelector("#editor[hidden]",{state:"attached"});
        assert.equal(await page.title(),name+" · Shaker");
        await page.tap("#share");
        await page.tap("#site summary");
        assert.equal(await page.inputValue("#projectName"),name);
        await page.fill("#projectName",text);
        assert.match(await page.textContent("#download"),/^Download [a-zA-Z0-9-]+\.zip$/);
        assert.equal(await page.textContent("#preview"),source);
        await inert(page);
        const blocked = await page.evaluate(()=>new Promise(resolve=>{
            document.addEventListener("securitypolicyviolation",e=>resolve([e.effectiveDirective,e.blockedURI]),{once:true});
            const test = document.createElement("script");
            test.textContent = "window.ran=true";
            document.head.append(test);
            test.remove();
            setTimeout(()=>resolve(null),1000);
        }));
        assert.deepEqual(blocked,["script-src-elem","inline"]);
        await inert(page);
        assert.deepEqual(requests,[]);
        assert.deepEqual(errors,[]);
        console.log("Literal names, source, view text and diagnostics, bounded links, fuel and page policy passed");
    } finally { await context.close(); }
};
