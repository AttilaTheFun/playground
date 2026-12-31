// Run against the unpacked release site. Keep the Pages project prefix in every URL.
const {chromium} = require("playwright-core")
const {createServer} = require("node:http")
const {readFile, readdir, stat} = require("node:fs/promises")
const {resolve, sep, extname} = require("node:path")
const assert = require("node:assert/strict")

const root = resolve(process.argv[2])
const prefix = "/shaker/"
const types = {".js":"text/javascript", ".html":"text/html", ".wasm":"application/wasm",
    ".json":"application/json", ".png":"image/png", ".webp":"image/webp"}
const server = createServer(async (request, response) => {
    const url = new URL(request.url,"http://localhost")
    try {
        if (!url.pathname.startsWith(prefix)) throw Error("outside Pages site")
        let path = resolve(root, url.pathname.slice(prefix.length))
        if (path !== root && !path.startsWith(root+sep)) throw Error("invalid path")
        if ((await stat(path)).isDirectory()) {
            if (!url.pathname.endsWith("/")) {
                return response.writeHead(301,{Location:url.pathname+"/"+url.search}).end()
            }
            path += "/index.html"
        }
        const bytes = await readFile(path)
        response.writeHead(200,{"Content-Type":types[extname(path)] || "application/octet-stream"})
        response.end(bytes)
    } catch { response.writeHead(404).end() }
})

async function main() {
    await new Promise(resolve=>server.listen(0,"127.0.0.1",resolve))
    const base = "http://127.0.0.1:"+server.address().port+prefix
    const browser = await chromium.launch({executablePath:process.env.CDP_CHROME || undefined})
    try {
        const page = await browser.newPage({viewport:{width:1280,height:800}})
        const errors = []
        page.setDefaultTimeout(12000)
        page.on("pageerror",error=>errors.push(error.message))
        page.on("response",r=>{if (r.status()>=400) errors.push(r.url())})
        async function visit(path) {
            await page.goto(base+path)
            await page.waitForFunction(()=>window.__isoLastTree && document.body.innerText.includes("Quick Start"))
            await page.waitForFunction(()=>!document.querySelector("[role=alert]"))
            const links = await page.evaluate(()=>Array.from(document.links,link=>link.href))
            assert.ok(links.includes(base+"documentation/"))
            assert.ok(links.includes("https://github.com/AttilaTheFun/shaker"))
            for (const href of links) {
                if (!href.startsWith(base)) continue
                const address = new URL(href)
                const file=address.pathname.slice(prefix.length)
                await stat(resolve(root,file,file.endsWith("/") || !file ? "index.html":""))
            }
            return links
        }
        const links=await visit("")
        assert.ok(links.includes(base+"app/"))
        assert.ok(links.includes(base+"play/"))
        assert.ok(links.includes(base+"orbit/"))
        assert.ok(links.includes(base+"examples/orbit/"))
        await page.waitForFunction(()=>[...document.images].some(i=>i.src.includes("orbit.webp") && i.naturalWidth))
        assert.ok(links.includes(base+"documentation/downloads/"))
        await page.getByText("Watch",{exact:true}).click()
        await page.waitForFunction(()=>[...document.images].some(i=>i.src.includes("meridian.webp") && i.naturalWidth))
        await page.getByText("Room",{exact:true}).click()
        await page.waitForFunction(()=>[...document.links].some(a=>a.innerText.includes("Explore") &&
            a.href.endsWith("/examples/living-room/")))
        await page.getByText("Ceramics",{exact:true}).click()
        await page.waitForFunction(()=>[...document.images].some(i=>i.src.includes("eclipse.webp") && i.naturalWidth))

        const quick=await visit("quick-start/")
        assert.ok(quick.includes(base+"app/?ISO_SHAKER_TEMPLATE=Counter"))
        assert.ok(quick.includes(base+"play/"))
        assert.ok(quick.includes(base+"examples/slalom/"))
        for(const section of ["documentation","examples"]) {
            await visit(section+"/")
            const entries=await readdir(resolve(root,section),{withFileTypes:true})
            for (const entry of entries.filter(e=>e.isDirectory())) {
                const path=section+"/"+entry.name+"/"
                const links=await visit(path)
                if (entry.name==="downloads") assert.ok(links.includes("https://github.com/AttilaTheFun/shaker/releases/latest"))
                if (/^[A-Z]/.test(entry.name)) {
                    await page.waitForFunction(()=>document.body.innerText.includes("SYMBOLS"))
                }
                const text=await page.locator("body").innerText()
                assert.doesNotMatch(text,/Couldn’t load|Page unavailable|Unknown member/)
                if (entry.name==="slalom") {
                    assert.ok(links.includes(base+"play/"))
                    assert.ok(links.includes("https://github.com/AttilaTheFun/shaker/blob/main/Examples/Slalom/Main.swift"))
                    assert.match(text,/entire Swift file/)
                }
                if (entry.name==="counter") {
                    await page.getByText("Tap me",{exact:true}).click()
                    await page.getByText("Tapped 1 times").waitFor()
                }
            }
        }
        await page.setViewportSize({width:320,height:568})
        await visit("")
        const play = page.getByRole("link",{name:/Play Orbit/i})
        assert.equal(await play.count(),1)
        const bounds = await play.boundingBox()
        assert.ok(bounds && bounds.y>=0 && bounds.y+bounds.height<=568,
            "The smallest phone should show Play Orbit beside the cover without scrolling")
        assert.equal(await play.evaluate(a=>a.href),base+"orbit/")
        await page.setViewportSize({width:390,height:844})
        await page.emulateMedia({colorScheme:"dark"})
        const mobile=await visit("")
        assert.ok(mobile.includes(base+"orbit/"))
        await play.waitFor({state:"visible"})
        const compact = await play.boundingBox()
        assert.ok(compact && compact.y+compact.height<=390,"Play sits beside the Orbit tab")
        await page.getByRole("link",{name:/astronaut/i}).click()
        await page.waitForURL(base+"examples/orbit/")
        await page.waitForFunction(()=>window.__isoLastTree &&
            [...document.links].some(a=>a.innerText.includes("Play Orbit") && a.href.endsWith("/shaker/orbit/")))
        await visit("documentation/")
        await page.getByText("Browse +",{exact:true}).click()
        await page.getByText("3D Studio",{exact:true}).click()
        await page.waitForURL(base+"documentation/studio/")
        await page.goto(base+"playground/?ISO_SHAKER_TEMPLATE=Counter#source")
        await page.waitForURL(base+"app/?ISO_SHAKER_TEMPLATE=Counter#source")
        await page.waitForFunction(()=>document.body.innerText.includes("Counter"))
        assert.deepEqual(errors,[])
        console.log("Shaker homepage, navigation, API reference, samples and editor passed")
    } finally {await browser.close()}
}
main().catch(error=>{console.error(error);process.exitCode=1}).finally(()=>server.close())
