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
    // The optional extra frame is empty until Run. Reverting, returning
    // to Play, or opening a different file must discard it.
    const edit = await open("");
    await edit.tap("#remix");
    await edit.evaluate(()=>{
        const post=MessagePort.prototype.postMessage;
        window.editMessages=[];
        MessagePort.prototype.postMessage=function(data,...rest) {
            window.editMessages.push(Object.keys(data));
            return post.call(this,data,...rest);
        };
    });
    const frames=edit.locator('iframe[sandbox="allow-scripts"]');
    await edit.fill("#code",game+"\n// first");
    await edit.fill("#code",game+"\n// second");
    assert.equal(await frames.count(),3);
    assert.deepEqual(await edit.evaluate(()=>window.editMessages),[]);
    await edit.fill("#code",game);
    assert.equal(await frames.count(),2);
    await edit.fill("#code",game+"\n// next");
    assert.equal(await frames.count(),3);
    await edit.tap("#close");
    assert.equal(await frames.count(),2);
    await edit.tap("#remix");
    await edit.fill("#code",game+"\n// edit");
    await edit.evaluate(()=>window.spare=document.querySelectorAll("iframe")[2]);
    await run(edit);
    assert(await edit.evaluate(()=>window.spare.isConnected));
    await edit.tap("#remix");
    await edit.fill("#code",counter);
    await edit.evaluate(()=>window.oldKind=document.querySelectorAll("iframe")[2]);
    await run(edit);
    assert(await edit.evaluate(()=>!window.oldKind.isConnected));
    await edit.tap("#screen button");
    await edit.getByText("Tapped 1 times").waitFor();
    await edit.tap("#remix");
    await edit.fill("#code",counter+"\n// new file");
    edit.once("dialog",dialog=>dialog.accept());
    await edit.setInputFiles("#file",{name:"New.swift",mimeType:"text/plain",buffer:Buffer.from(game)});
    await edit.getByText("Review and run",{exact:true}).waitFor();
    assert.equal(await frames.count(),2);
    await run(edit);
    await edit.close();
    console.log("Empty edit worker, reuse, cancellation, type change and file change passed");
    const draft = await open("#swift="+gzipSync(counter).toString("base64url"));
    const initialURL = draft.url();
    const unloadGuard = () => draft.evaluate(()=>!window.dispatchEvent(new Event("beforeunload",{cancelable:true})));
    await draft.tap("#remix");
    assert.equal(await unloadGuard(),false);
    await draft.locator("#code").press("End");
    await draft.keyboard.insertText(" ");
    assert.equal(await draft.textContent("#filename"),"Main.swift •");
    assert.equal(await unloadGuard(),true);
    await draft.keyboard.press("Control+z");
    assert.equal(await draft.inputValue("#code"),counter);
    assert.equal(await draft.textContent("#filename"),"Main.swift");
    assert.equal(await unloadGuard(),false);
    const revised = counter.replace("+= 1","+= 3");
    await draft.fill("#code",revised);
    await run(draft);
    await draft.tap("#screen button");
    await draft.getByText("Tapped 3 times").waitFor();
    assert.equal(await unloadGuard(),true);
    const prompts=[];
    draft.on("dialog",async dialog=>{
        prompts.push(dialog.type());
        if (prompts.length===1) await dialog.dismiss();
        else await dialog.accept();
    });
    await draft.evaluate(()=>{location.hash=""});
    await draft.waitForURL(initialURL);
    assert.deepEqual(prompts,["confirm"]);
    assert.equal(await draft.inputValue("#code"),revised);
    await draft.tap("#screen button");
    await draft.getByText("Tapped 6 times").waitFor();
    await Promise.all([draft.waitForEvent("load"),draft.evaluate(()=>{location.hash=""})]);
    await draft.waitForFunction(()=>performance.getEntriesByName("shaker:ready").length);
    assert.deepEqual(prompts,["confirm","confirm"]);
    assert.equal(await draft.inputValue("#code"),game);
    assert.equal(await unloadGuard(),false);
    await draft.close();
    console.log("Undo clears edit marker, cancelling a link preserves running state, discarding prompts once");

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
