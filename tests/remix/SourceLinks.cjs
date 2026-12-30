// The player should receive exactly one selected Swift source. Local
// packaging must also work before any Pages deployment or GitHub login.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const {execFileSync,spawnSync} = require("node:child_process");
const {gunzipSync} = require("node:zlib");

module.exports = async function sourceLinks(base,open,original,score) {
    const dir = fs.mkdtempSync(path.join(require("node:os").tmpdir(),"shaker-link-"));
    try {
        const swift = path.join(dir,"Main.swift");
        fs.writeFileSync(path.join(dir,"Secret.swift"),"unrelated file");
        const command = ["link",dir,"--player-url",base];
        function draft(source) {
            fs.writeFileSync(swift,source);
            const result = JSON.parse(execFileSync(process.env.SHAKER_CLI,command,{timeout:10000}));
            assert(result.url.startsWith(base+"#swift="));
            const slug=result.url.slice((base+"#swift=").length);
            assert.match(slug,/^[a-zA-Z0-9_-]{1,90000}$/);
            const bytes=Buffer.from(slug,"base64url");
            assert.equal(result.compressedBytes,bytes.length);
            assert.equal(result.sourceBytes,Buffer.byteLength(source));
            assert.deepEqual(result.assets,[]);
            assert.deepEqual(gunzipSync(bytes),fs.readFileSync(swift));
            return result.url;
        }
        const game = "// Private slopes · 雪\n"+original.replace("return 92","return 240");
        const first = draft(game);
        const page = await open(first);
        assert.equal(await page.inputValue("#code"),game);
        await page.tap("#start");
        await score(page,"02");
        await page.close();
        // Even a file containing a valid game must use the same entry
        // point as the player. Don't send a recipient an untested screen.
        for (const source of ["import SwiftUI\n", "  import\tSwiftUI\n"+game]) {
            fs.writeFileSync(swift,source);
            const result=spawnSync(process.env.SHAKER_CLI,command,{timeout:10000});
            assert(result.status>0);
            assert.equal(result.stdout.length,0);
            assert.match(result.stderr.toString(),/SwiftUI source links are not yet supported/);
        }
        // Input and compressed output can both be larger than a pipe.
        const padding = require("node:crypto").randomBytes(50000).toString("base64");
        const large = game+"\n//"+padding.slice(0,65536-Buffer.byteLength(game)-3);
        draft(large);
        for (const invalid of [large+"x","func broken("]) {
            fs.writeFileSync(swift,invalid);
            const result=spawnSync(process.env.SHAKER_CLI,command,{timeout:10000});
            assert(result.status>0);
            assert.equal(result.stdout.length,0);
        }
        const again=await open(first);
        assert.equal(await again.inputValue("#code"),game);
        await again.close();
        console.log("Native source links reopened in Chromium, scoped to one file and independent of later edits");
    } finally { fs.rmSync(dir,{recursive:true,force:true}); }
};
