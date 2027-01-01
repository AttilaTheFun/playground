// Real FTLS bytes in Chromium. Run against a staged site under a subpath,
// with static files only. Never publish a Gist or contact a remote host.
const { chromium } = require("playwright-core");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const {createServer} = require("node:http");
const {gzipSync} = require("node:zlib");

async function exercise() {
    const files = new Map();
    const types = {
        "project.json":"application/json", "snapshot.js":"text/javascript", "site.js":"text/javascript", "LICENSE":"text/plain",
        "FTLS-LICENSE.txt":"text/plain", "Swift-LICENSE.txt":"text/plain", "WASI-LICENSES.txt":"text/plain",
        "index.html":"text/html", "player.css":"text/css", "Main.swift":"text/plain",
        "ftls.json":"application/json", "ftls.wasm":"application/wasm", "runtime.js":"text/javascript", "player.js":"text/javascript"
    };
    for (const name in types)
        files.set(name, gzipSync(fs.readFileSync(path.join(process.argv[2], name))));
    // Exercise a game supplied to the general player separately from its starter view.
    const course = path.join(__dirname, "fixtures/Slalom/Main.swift");
    files.set("Main.swift", gzipSync(fs.readFileSync(course)));
    files.set("project.json", gzipSync(JSON.stringify({name:"Slalom", origin:"Test fixture"})));
    if (process.env.SHAKER_TIMING) {
        types["Counter.html"]="text/html";
        files.set("Counter.html",gzipSync(fs.readFileSync(path.join(__dirname,"Counter.html"))));
    }
    let tamper = false;
    let compilerRequests = 0;
    const served=[];
    const server = createServer((req, res) => {
        const name = req.url.slice("/play/".length) || "index.html";
        if (req.method !== "GET" || !req.url.startsWith("/play/") || !files.has(name)) {
            res.writeHead(404);
            return res.end();
        }
        if (name === "ftls.wasm") compilerRequests++;
        res.writeHead(200, {"Content-Type":types[name], "Cache-Control":"public,max-age=3600", "Content-Encoding":"gzip"});
        if (process.env.SHAKER_TIMING) served.push({name,bytes:files.get(name).length});
        res.end(tamper && name === "ftls.wasm" ? gzipSync("bad") : files.get(name));
    });
    const browser = await chromium.launch({executablePath:process.env.CHROMIUM});
    try {
        await new Promise(r => server.listen(0,"127.0.0.1",r));
        const base = "http://127.0.0.1:" + server.address().port + "/play/";
        if (process.env.SHAKER_TIMING)
            return await require("./Timing.cjs")(browser,base,served);
        const mobile = await browser.newContext({viewport:{width:390,height:844},isMobile:true,hasTouch:true});
        const errors = [];
        mobile.on("request", req => {
            if (!req.url().startsWith(base) && !req.url().startsWith("blob:")) errors.push(req.url());
        });
        mobile.on("page", page => {
            page.on("pageerror", e => errors.push(e.message));
            page.setDefaultTimeout(8000);
        });
        const open = async url => {
            const page = await mobile.newPage();
            await page.goto(url);
            await page.waitForFunction(() => performance.getEntriesByName("shaker:ready").length);
            console.log(await page.evaluate(() => ({
                readyMs:performance.getEntriesByName("shaker:ready")[0].startTime,
                build:document.querySelector("#build").textContent,
                transferred:performance.getEntries().filter(e => ["resource","navigation"].includes(e.entryType))
                    .reduce((n,e) => n + e.transferSize,0)
            })));
            return page;
        };
        const page = await open(base);
        const original = await page.inputValue("#code");
        // Exercise the actual runtime boundaries independently of compiler diagnostics.
        const rejected = await page.evaluate(async cases => {
            const {gameWorker,validateFrame} = await import("./runtime.js");
            const url = URL.createObjectURL(new Blob(["("+gameWorker.toString()+")()"],{type:"text/javascript"}));
            const worker = new Worker(url);
            const results = [];
            try {
                for (const suffix of cases.sections) {
                    const wasm = new Uint8Array([0,97,115,109,1,0,0,0,...suffix]);
                    const response = await new Promise((resolve,reject) => {
                        worker.onmessage = e => resolve(e.data);
                        worker.onerror = reject;
                        worker.postMessage({wasm});
                    });
                    results.push(response.error);
                }
            } finally { worker.terminate(); URL.revokeObjectURL(url); }
            const numbers = values => values.map(x => x === null ? NaN : x);
            const zero = Array(8).fill(0);
            const frames = [
                ...cases.marks.map(mark => ({state:zero,frame:new Float32Array(numbers(mark))})),
                ...cases.states.map(state => ({state:numbers(state),frame:new Float32Array()})),
                {state:zero,frame:new Float32Array(Array(cases.markCount).fill([1,0,0,0,1,1,0,0]).flat())}
            ];
            for (const frame of frames) {
                try { validateFrame(frame); results.push("accepted"); }
                catch (error) { results.push(error.message); }
            }
            return results;
        }, require("./Refusals.json"));
        assert.deepEqual(rejected,[...Array(5).fill("Unsupported module section"),"Invalid section length",
            "Incomplete module","Invalid coordinate","Invalid radius","Invalid shape","Invalid shape",
            "Invalid shape","Invalid coordinate",...Array(6).fill("Invalid game frame")]);

        // A frame already sent to the game belongs to the previous Swift.
        // The new program starts from that frame, even if compilation wins.
        const duringRun = await page.evaluate(async source => {
            const {Player} = await import("./runtime.js");
            const session = new Player();
            try {
                await session.build(source);
                await session.tick(0,180,2);
                const [frame,edited] = await Promise.all([
                    session.tick(1/60,180,1),
                    session.build(source.replace("return 92","return 240"))
                ]);
                const failed = session.build("func broken(").then(()=>false,()=>true);
                const blocked = await session.tick(1/60,180,1);
                const rejected = await failed;
                const resumed = await session.tick(1/60,180,1);
                return {frame:frame.state, edited:edited.state, blocked:blocked===undefined,
                    rejected, resumed:resumed.state};
            } finally { session.close(); }
        },original);
        assert.deepEqual(duringRun.edited,duringRun.frame);
        assert(duringRun.blocked && duringRun.rejected);
        assert(duringRun.resumed[4] > duringRun.edited[4]);

        // Compare logical drawing commands before the different rasterizers run.
        if (process.env.SHAKER_CLI) {
            const {execFileSync} = require("node:child_process");
            const native = JSON.parse(execFileSync(process.env.SHAKER_CLI,
                ["run",course,"--start","--frames","90","--x","180"]));
            const probe = await mobile.newPage();
            await probe.goto(base + "Main.swift");
            const replay = await probe.evaluate(async source => {
                const {Player} = await import("./runtime.js");
                const player = new Player();
                await player.build(source);
                let result = await player.tick(0,180,2);
                for (let i=0;i<90;i++) result = await player.tick(1/60,180,1);
                return {state:result.state,frame:Array.from(result.frame)};
            }, original);
            await probe.close();
            assert.deepEqual(native.state.map(Math.fround), replay.state);
            assert.deepEqual(native.marks.flat().map(Math.fround), replay.frame);
            console.log("Matched native state and %d marks after 90 frames",native.marks.length);
        }
        const submit = async source => {
            await page.fill("#code",source);
            await page.tap("#run");
            await page.waitForFunction(() => !document.querySelector("#run").disabled);
        };

        // Probe from both opaque frames, even though guest Wasm has no imports.
        await page.evaluate(() => {
            localStorage.setItem("test","sentinel");
            document.cookie = "test=sentinel";
            window.testToken = "sentinel";
        });
        const frames = page.frames().slice(1);
        assert.equal(frames.length,2);
        for (const frame of frames) {
            const failures = await frame.evaluate(async () => {
                const accessible = [];
                const probes = {
                    parent:() => parent.document, credentials:() => parent.testToken,
                    cookies:() => document.cookie, storage:() => localStorage.getItem("test"),
                    database:() => indexedDB.open("test"), cache:() => caches.keys(),
                    serviceWorker:() => navigator.serviceWorker.getRegistrations(),
                    network:() => fetch("/probe")
                };
                for (const name in probes) {
                    try { await probes[name](); accessible.push(name); } catch {}
                }
                return accessible;
            });
            assert.deepEqual(failures,[]);
        }

        // Force a trap after publication, then repair the Swift. The
        // zero-delta candidate check succeeds but the first real tick fails.
        await page.tap("#remix");
        const expensive = original.replace("next.time += dt",
            "if pressed == 2 { next.time += wrap(513, 1) }");
        await submit(expensive);
        await page.tap("#start");
        await page.waitForSelector("#error:visible");
        assert.match(await page.innerText("#error"), /Game paused.*512/);
        await page.tap("#remix");
        await submit(original);
        assert.equal(await page.innerText("#start"),"Start run");
        await page.tap("#source");
        const download = page.waitForEvent("download");
        await page.tap("#save");
        const file = await download;
        assert.equal(file.suggestedFilename(),"Main.swift");
        assert.equal(fs.readFileSync(await file.path(),"utf8"),original);
        await page.tap("#close");

        const score = (p, value) => p.waitForFunction(v => document.querySelector("#score").textContent === v,value);
        if (process.env.SHAKER_CLI) await require("./SourceLinks.cjs")(base,open,original,score);
        await page.tap("#start");
        await score(page,"01");
        await page.tap("#remix");
        for (const invalid of [
            "func broken(",
            original.replace("return 92","while true {}\nreturn 92"),
            original.replace("return 92","return 0 / 0"),
            original.replace("return 92","return 900000"),
            original.replace("return Mark(kind: 0","return Mark(kind: 1")
        ]) {
            await submit(invalid);
            assert.match(await page.innerText("#build"),/retained/);
            assert.equal(await page.innerText("#score"),"01");
        }
        const modified = original.replace("return 92","return 240") +
            '\n// </script><img src="/unexpected" onerror="alert(1)">';
        await submit(modified);
        assert.equal(await page.innerText("#score"),"01");
        assert.equal(await page.locator("iframe").count(),2);
        console.log("Compatible edit",await page.innerText("#build"));
        await score(page,"02");
        await page.tap("#share");
        await page.waitForSelector("dialog[open]");
        assert.equal(await page.locator("img").count(),0);
        const link = await page.inputValue("#link");
        assert(link.startsWith(base+"#swift="));
        await page.tap("#cancel");
        for (const url of [link,link.replace("#swift=","#v=1&swift=")]) {
            const copy = await open(url);
            assert.equal(await copy.inputValue("#code"),modified);
            await copy.tap("#start");
            await score(copy,"02");
            await copy.close();
        }
        await page.reload();
        await page.waitForFunction(() => performance.getEntriesByName("shaker:ready").length);
        assert.equal(await page.inputValue("#code"),original);

        // Move right by touch to clear the second, narrower gate in the original.
        await page.tap("#start");
        await score(page,"01");
        const box = await page.locator("canvas").boundingBox();
        const session = await mobile.newCDPSession(page);
        await session.send("Input.dispatchTouchEvent",{type:"touchStart",touchPoints:[
            {x:box.x+box.width*0.72, y:box.y+box.height*0.7}
        ]});
        await score(page,"02");
        await session.send("Input.dispatchTouchEvent",{type:"touchEnd",touchPoints:[]});
        await require("./Screens.cjs")(hash => open(base+hash));
        const counter = fs.readFileSync(
            process.env.COUNTER || path.resolve(__dirname,"../fixtures/swiftui/TapState.swift"),"utf8");
        await require("./Offline.cjs")(browser,base,original,counter);
        await require("./Files.cjs")(hash => open(base+hash),original,counter);
        await require("./Untrusted.cjs")(browser,base,original,counter);
        assert.deepEqual(errors,[]);

        // A pinned, read-only Gist. The GitHub API is simulated here so
        // the test stays offline and cannot depend on a personal token.
        const gist = await browser.newPage();
        const revision = "abcd12345/" + "e".repeat(40);
        const calls = [];
        await gist.route("https://api.github.com/**", async route => {
            const request = route.request();
            calls.push([request.url(),request.method(),request.headers().authorization]);
            await route.fulfill({
                headers:{"access-control-allow-origin":"*"},
                json:{files:{"Main.swift":{content:modified}},owner:{login:"<img src=/probe>"}}
            });
        });
        await gist.goto(base+"#gist="+revision);
        await gist.waitForFunction(() => !document.querySelector("#start").disabled);
        assert.deepEqual(calls,[["https://api.github.com/gists/"+revision,"GET",undefined]]);
        assert.equal(await gist.inputValue("#code"),modified);
        assert.equal(await gist.locator("img").count(),0);
        assert.equal(await gist.innerText("#author"),"Gist @<img src=/probe>");
        await gist.click("#remix");
        assert.equal(await gist.innerText("#author"),"Remix of Gist @<img src=/probe>");
        await gist.click("#close");
        await gist.click("#share");
        await gist.click("#site summary");
        assert(await gist.isVisible("#online"));
        assert(!await gist.isChecked("#online"));
        await gist.fill("#projectName","../Powder Day");
        assert.equal(await gist.innerText("#download"),"Download Powder-Day.zip");

        // Start a fresh browser for each downloaded ZIP. Serve only its files
        // under a different prefix. The Pages endpoint is a local route mock.
        const {execFileSync} = require("node:child_process");
        const pin = JSON.parse(fs.readFileSync(path.join(process.argv[2],"ftls.json")));
        const remote = "https://attilathefun.github.io/shaker/runtime/ftls/"+pin.reactorSHA256+"/ftls.wasm";
        const serveCompiler = route => route.fulfill({
            path:path.join(process.argv[2],"ftls.wasm"),contentType:"application/wasm",
            headers:{"Access-Control-Allow-Origin":"*"}
        });
        const author = await browser.newPage({viewport:{width:390,height:844},isMobile:true,hasTouch:true});
        let attempts = 0, downloads = 0;
        author.on("download",()=>downloads++);
        await author.route(remote, route => {
            const headers = route.request().headers();
            assert(!headers.cookie && !headers.authorization && !headers.referer);
            attempts++;
            if (attempts===1) return route.abort();
            if (attempts===2) return route.fulfill({body:"wrong compiler",contentType:"application/wasm",
                headers:{"Access-Control-Allow-Origin":"*"}});
            return serveCompiler(route);
        });
        await author.goto(link);
        async function review() {
            await author.tap("#share");
            await author.tap("#site summary");
            assert(!await author.isChecked("#online"));
            await author.tap("#online");
            assert(await author.isChecked("#online"));
        }
        await review();
        assert.equal(attempts,0);
        for (let attempt=1;attempt<=2;attempt++) {
            await author.tap("#download");
            await author.waitForFunction(()=>document.querySelector("#siteStatus").textContent.includes("unavailable")
                && !document.querySelector("#download").disabled);
            const visible = await author.evaluate(() => {
                const status = document.querySelector("#siteStatus").getBoundingClientRect();
                const dialog = document.querySelector("#sharing").getBoundingClientRect();
                return status.top>=dialog.top && status.bottom<=dialog.bottom;
            });
            assert(visible);
            assert.equal(attempts,attempt);
            assert.equal(downloads,0);
            assert(await author.isEnabled("#online"));
        }
        await author.tap("#cancel");
        await review();
        for (const mode of ["local","pages"]) {
            const pending = (mode==="local" ? gist : author).waitForEvent("download");
            if (mode==="local") await gist.click("#download");
            else await author.tap("#download");
            const zip = await pending;
            assert.equal(zip.suggestedFilename(),mode==="local"?"Powder-Day.zip":"Shared-Swift.zip");
            const archive = await zip.path();
            const extract = (...args) => execFileSync("unzip",args,{maxBuffer:16*1024*1024});
            const names = extract("-Z1",archive).toString().trim().split("\n");
            assert.deepEqual(names.sort(),Object.keys(types).filter(n=>n!=="ftls.wasm"||mode==="local").sort());
            const exported = new Map(names.map(n=>[n,extract("-p",archive,n)]));
            assert.equal(exported.get("Main.swift").toString(),modified);
            for (const license of ["LICENSE","FTLS-LICENSE.txt","Swift-LICENSE.txt", "WASI-LICENSES.txt"])
                assert(exported.get(license).equals(fs.readFileSync(path.join(process.argv[2],license))));
            const test = await browser.newPage();
            const where = base+"published/";
            const unexpected = [];
            let requests = 0;
            await test.route("**/*", route => {
                const url = route.request().url();
                const name = url.slice(where.length) || "index.html";
                if (url.startsWith(where) && exported.has(name))
                    return route.fulfill({body:exported.get(name),contentType:types[name]});
                if (mode==="pages" && url===remote) {requests++;return serveCompiler(route);}
                unexpected.push(url);
                return route.abort();
            });
            await test.goto(where);
            await test.waitForFunction(()=>performance.getEntriesByName("shaker:ready").length);
            assert.equal(await test.inputValue("#code"),modified);
            assert.equal(await test.innerText("#author"),mode==="local" ? "Remix of Gist @<img src=/probe>" : "Shared Swift · Unverified");
            assert.equal(await test.locator("img").count(),0);
            await test.click("#start");
            await score(test,"01");
            assert.equal(requests,mode==="pages"?1:0);
            assert.deepEqual(unexpected,[]);
            console.log(mode,fs.statSync(archive).size,"bytes, reopened exported game");
            await test.close();
        }
        assert.equal(downloads,1);
        assert.equal(attempts,3);
        await author.close();
        await gist.goto(base+"#gist=abcd12345/latest");
        await gist.waitForSelector("#error:visible");
        assert.match(await gist.innerText("#error"),/pinned revision/);
        assert.equal(calls.length,1);
        await gist.close();

        // Follow the same revision link as the native share sheet, with
        // GitHub replaced by a read-only fixture. The remix must stand on
        // its own, including when the recipient has never opened the Gist.
        const phone = await browser.newPage({viewport:{width:390,height:844},isMobile:true,hasTouch:true});
        phone.setDefaultTimeout(8000);
        const pinned="fedcba12345/"+"a".repeat(40);
        const reads=[];
        await phone.route("https://api.github.com/**", async route=>{
            const req=route.request();
            reads.push([req.url(),req.method(),req.headers().authorization,req.headers().cookie]);
            return route.fulfill({headers:{"Access-Control-Allow-Origin":"*"},
                json:{files:{"Main.swift":{content:original}},owner:{login:"local-fixture"}}});
        });
        const pinnedURL=base+"#v=1&gist="+pinned;
        await phone.goto(pinnedURL);
        await phone.tap("#start");
        await score(phone,"01");
        await phone.tap("#source");
        assert(await phone.locator("#code").evaluate(el=>el.readOnly));
        assert.equal(await phone.inputValue("#code"),original);
        await phone.tap("#remix");
        const edited=original.replace("return 92","return 240");
        await phone.fill("#code",edited);
        await phone.tap("#run");
        await phone.waitForSelector("#editor[hidden]",{state:"attached"});
        assert.equal(await phone.innerText("#score"),"01");
        await score(phone,"02");
        await phone.tap("#share");
        await phone.waitForSelector("#sharing[open]");
        assert.equal(await phone.textContent("#preview"),edited);
        const playable=await phone.inputValue("#link");
        assert(playable.startsWith(base+"#swift="));
        assert(!playable.includes(pinned));
        const recipient=await browser.newPage({viewport:{width:390,height:844},isMobile:true,hasTouch:true});
        recipient.setDefaultTimeout(8000);
        await recipient.route("https://api.github.com/**",route=>route.abort());
        await recipient.goto(playable);
        await recipient.tap("#start");
        await score(recipient,"02");
        assert.equal(await recipient.inputValue("#code"),edited);
        await recipient.close();
        await phone.reload();
        await phone.waitForSelector("#share:enabled");
        assert.equal(phone.url(),pinnedURL);
        assert.equal(await phone.inputValue("#code"),original);
        assert.deepEqual(reads,Array(2).fill(["https://api.github.com/gists/"+pinned,"GET",undefined,undefined]));
        await phone.close();
        console.log("Pinned Slalom → Remix → standalone link and original revision passed");

        // Keep the real HTTP cache active. A page route would hide the
        // stale response and allow a retry with the wrong fetch policy.
        tamper = true;
        compilerRequests = 0;
        const invalid = await browser.newPage();
        invalid.setDefaultTimeout(8000);
        // A prestarted frame must never see unverified bytes. On recovery,
        // observe that the parent transfers ownership of the full reactor.
        await invalid.addInitScript(()=>{
            if (top !== window) return;
            window.reactors = [];
            const send = MessagePort.prototype.postMessage;
            MessagePort.prototype.postMessage = function(message,...args) {
                const bytes = message?.bytes;
                if (!(bytes instanceof ArrayBuffer)) return send.call(this,message,...args);
                const length = bytes.byteLength;
                send.call(this,message,...args);
                window.reactors.push([length,bytes.byteLength]);
            };
        });
        const badCompiler = async attempts => {
            await invalid.waitForSelector("#error:visible");
            assert.match(await invalid.innerText("#error"),/version mismatch/);
            assert.equal(await invalid.locator("iframe").count(),0);
            assert(await invalid.isDisabled("#share"));
            assert.deepEqual(await invalid.evaluate(()=>window.reactors),[]);
            assert.equal(compilerRequests,attempts);
        };
        await invalid.goto(base);
        await badCompiler(1);
        await invalid.click("#remix");
        await invalid.fill("#code",edited);
        await invalid.click("#run");
        await badCompiler(2);
        tamper = false;
        await invalid.click("#run");
        await invalid.waitForSelector("#share:enabled");
        assert.equal(await invalid.inputValue("#code"),edited);
        assert.equal(compilerRequests,3);
        assert.equal(await invalid.locator("iframe").count(),2);
        const size = fs.statSync(path.join(process.argv[2],"ftls.wasm")).size;
        assert.deepEqual(await invalid.evaluate(()=>window.reactors),[[size,0]]);
        await invalid.click("#start");
        await score(invalid,"02");
        // A new file gets a fresh compiler instance from the repaired cache.
        await invalid.click("#source");
        invalid.once("dialog",dialog=>dialog.accept());
        await invalid.setInputFiles("#file",{name:"Counter.swift",mimeType:"text/plain",buffer:Buffer.from(counter)});
        await invalid.getByText("Review and run",{exact:true}).waitFor();
        await invalid.click("#run");
        await invalid.click("#screen button");
        await invalid.getByText("Tapped 1 times").waitFor();
        assert.equal(compilerRequests,3);
        assert.deepEqual(await invalid.evaluate(()=>window.reactors),[[size,0],[size,0]]);
        await invalid.close();
        console.log("Rejected stale compiler twice, recovered edits on Run and reused the verified response");
    } finally {
        await browser.close();
        server.close();
    }
}
exercise().catch(e => { console.error(e); process.exitCode = 1; });
