const assert = require("node:assert/strict");
const {gzipSync} = require("node:zlib");

module.exports = async function files(open,game,counter) {
    async function select(page,source) {
        await page.tap("#source");
        await page.setInputFiles("#file",{name:"Other.swift",mimeType:"text/plain",buffer:Buffer.from(source)});
        await page.getByText("Review and run",{exact:true}).waitFor();
        assert(await page.isDisabled("#share"));
    }
    async function run(page) {
        await page.tap("#run");
        await page.waitForSelector("#editor[hidden]",{state:"attached"});
        assert.equal(await page.locator('iframe[sandbox="allow-scripts"]').count(),2);
        assert(await page.isEnabled("#share"));
    }
    const slope = await open("");
    await slope.tap("#start");
    await slope.waitForFunction(()=>document.querySelector("#score").textContent==="01");
    // Same bytes in a different file still start a different game.
    await select(slope,game);
    await run(slope);
    assert.equal(await slope.textContent("#score"),"00");
    assert(await slope.isVisible("#start"));
    assert.equal(await slope.textContent("#start"),"Start run");
    await slope.close();

    const page = await open("#swift="+gzipSync(counter).toString("base64url"));
    await page.tap("#screen button");
    await page.getByText("Tapped 1 times").waitFor();
    await select(page,"import SwiftUI\nfunc broken(");
    await page.tap("#run");
    await page.waitForSelector("#error:visible");
    assert.equal(await page.locator("iframe").count(),2);
    await page.tap("#close");
    await page.tap("#screen button");
    await page.getByText("Tapped 2 times").waitFor();
    assert.equal(await page.title(),"Counter · Shaker");
    await page.tap("#remix");
    await page.fill("#code",counter);
    assert(await page.isDisabled("#share"));
    const changed = counter.replace("count = 0","count = 28");
    await page.fill("#code",changed);
    await run(page);
    await page.getByText("Tapped 28 times").waitFor();
    assert.equal(await page.title(),"Other · Shaker");
    await page.tap("#screen button");
    await page.getByText("Tapped 29 times").waitFor();
    await page.tap("#remix");
    page.once("dialog",dialog=>dialog.dismiss());
    await page.setInputFiles("#file",{name:"Cancel.swift",mimeType:"text/plain",buffer:Buffer.from(game)});
    assert.equal(await page.inputValue("#code"),changed);
    await page.fill("#code",changed.replace("+= 1","+= 3"));
    await run(page);
    await page.tap("#screen button");
    await page.getByText("Tapped 32 times").waitFor();
    await page.close();
    console.log("New files start independent games and screens, failed replacements retain the old preview");
};
