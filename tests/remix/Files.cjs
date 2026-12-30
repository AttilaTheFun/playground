const assert = require("node:assert/strict");
const {gzipSync,gunzipSync} = require("node:zlib");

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
    const sharing = await open("");
    await sharing.evaluate(()=>{
        window.writes = [];
        Object.defineProperty(navigator,"clipboard",{value:{
            writeText:link=>new Promise(resolve=>{
                window.writes.push(link);
                window.finishCopy = resolve;
            })
        }});
    });
    async function holdShare() {
        await sharing.evaluate(()=>{
            const button = document.querySelector("#share");
            const share = button.onclick;
            window.finishCompression = null;
            button.onclick = () => {
                button.onclick = share;
                const read = Response.prototype.arrayBuffer;
                Response.prototype.arrayBuffer = function() {
                    Response.prototype.arrayBuffer = read;
                    const bytes = read.call(this);
                    return new Promise(resolve=>{ window.finishCompression = () => resolve(bytes); });
                };
                window.pendingShare = share();
            };
        });
        await sharing.tap("#share");
        await sharing.waitForFunction(()=>typeof window.finishCompression==="function");
    }
    async function releaseStaleShare() {
        await sharing.evaluate(async ()=>{
            window.finishCompression();
            await window.pendingShare;
        });
        assert(!await sharing.isVisible("#sharing"));
        assert.equal(await sharing.inputValue("#link"),"");
        assert.equal(await sharing.textContent("#preview"),"");
        assert.deepEqual(await sharing.evaluate(()=>window.writes),[]);
    }
    async function reviewLink(source) {
        await sharing.tap("#share");
        await sharing.waitForSelector("#sharing[open]");
        assert.equal(await sharing.textContent("#preview"),source);
        const link = await sharing.inputValue("#link");
        const compressed = new URLSearchParams(new URL(link).hash.slice(1)).get("swift");
        assert.equal(gunzipSync(Buffer.from(compressed,"base64url")).toString("utf8"),source);
        return link;
    }
    async function cancelReview() {
        await sharing.tap("#cancel");
        await sharing.waitForFunction(()=>document.querySelector("#preview").textContent === ""
            && document.querySelector("#link").value === "");
    }

    // Double tap Share. Cancel the faster second review before the first finishes.
    await holdShare();
    await reviewLink(game);
    await cancelReview();
    await releaseStaleShare();

    // Replace the entire project while Slalom is still being compressed.
    await holdShare();
    await select(sharing,counter);
    await run(sharing);
    await releaseStaleShare();
    await reviewLink(counter);
    await cancelReview();

    // Keep the same project and change only the increment during compression.
    await holdShare();
    await sharing.tap("#remix");
    const changedCounter = counter.replace("+= 1","+= 3");
    assert.notEqual(changedCounter,counter);
    await sharing.fill("#code",changedCounter);
    await run(sharing);
    await releaseStaleShare();
    const changedLink = await reviewLink(changedCounter);

    // A late clipboard result for Counter must not close Slalom's new review.
    await sharing.evaluate(()=>{
        const button = document.querySelector("#copy");
        const copy = button.onclick;
        button.onclick = () => { window.pendingCopy=copy(); };
    });
    await sharing.tap("#copy");
    assert.deepEqual(await sharing.evaluate(()=>window.writes),[changedLink]);
    await cancelReview();
    sharing.once("dialog",dialog=>dialog.accept());
    await select(sharing,game);
    await run(sharing);
    await reviewLink(game);
    await sharing.evaluate(async ()=>{
        window.finishCopy();
        await window.pendingCopy;
    });
    assert(await sharing.isVisible("#sharing"));
    assert.equal(await sharing.textContent("#preview"),game);
    assert.deepEqual(await sharing.evaluate(()=>window.writes),[changedLink]);
    await sharing.close();
    console.log("Share cancellation, project switch, live edit and late clipboard completion passed");

    // Keep one empty frame throughout an edit, including Undo to the
    // original source. Detaching it can erase Safari's Redo history.
    const edit = await open("");
    async function hideAndReturn() {
        // Simulate a persisted page transition. Headless tabs can all
        // remain visible even when another page is brought to the front.
        await edit.evaluate(()=>{
            for (const hidden of [true,false]) {
                Object.defineProperties(document,{
                    hidden:{configurable:true,value:hidden},
                    visibilityState:{configurable:true,value:hidden?"hidden":"visible"}
                });
                document.dispatchEvent(new Event("visibilitychange"));
                window.dispatchEvent(new PageTransitionEvent(hidden?"pagehide":"pageshow",{persisted:true}));
            }
            delete document.hidden;
            delete document.visibilityState;
        });
    }
    await edit.evaluate(async ()=>{
        const {Player}=await import("./runtime.js");
        const timer=window.setTimeout;
        window.idleTimers=0;
        window.setTimeout=(fn,ms,...args)=>{
            if (ms===30000) window.idleTimers++;
            return timer(fn,ms,...args);
        };
        const prepare=Player.prototype.prepareEdit;
        window.preparations=0;
        Player.prototype.prepareEdit=function() {
            window.preparations++;
            return prepare.call(this);
        };
        const post=MessagePort.prototype.postMessage;
        window.editMessages=[];
        MessagePort.prototype.postMessage=function(data,...rest) {
            window.editMessages.push(Object.keys(data));
            return post.call(this,data,...rest);
        };
    });
    const frames=edit.locator('iframe[sandbox="allow-scripts"]');
    await edit.tap("#remix");
    assert.equal(await edit.evaluate(()=>window.preparations),1);
    assert.equal(await frames.count(),3);
    await edit.evaluate(()=>window.firstSpare=document.querySelectorAll("iframe")[2]);
    await edit.tap("#remix");
    assert.equal(await edit.evaluate(()=>window.preparations),1);
    assert.equal(await frames.count(),3);
    assert(await edit.evaluate(()=>window.firstSpare.isConnected));
    await edit.tap("#close");
    await hideAndReturn();
    assert.equal(await frames.count(),2);
    assert(await edit.evaluate(()=>!window.firstSpare.isConnected));
    assert.deepEqual(await edit.evaluate(()=>window.editMessages),[]);
    await edit.tap("#remix");
    assert.equal(await edit.evaluate(()=>window.preparations),2);
    await edit.evaluate(()=>window.editSpare=document.querySelectorAll("iframe")[2]);
    await edit.keyboard.type("x");
    assert.equal(await edit.inputValue("#code"),"x"+game);
    await hideAndReturn();
    await edit.keyboard.press("Control+z");
    assert.equal(await edit.inputValue("#code"),game);
    assert.equal(await frames.count(),3);
    assert(await edit.evaluate(()=>window.editSpare.isConnected));
    await edit.keyboard.press("Control+Shift+z");
    assert.equal(await edit.inputValue("#code"),"x"+game);
    await edit.fill("#code",game+"\n// first");
    await edit.fill("#code",game+"\n// second");
    assert.equal(await edit.evaluate(()=>window.preparations),2);
    assert.equal(await frames.count(),3);
    assert.deepEqual(await edit.evaluate(()=>window.editMessages),[]);
    await edit.fill("#code",game);
    assert.equal(await frames.count(),3);
    await edit.fill("#code",game+"\n// next");
    assert.equal(await frames.count(),3);
    assert(await edit.evaluate(()=>window.editSpare.isConnected));
    assert.equal(await edit.evaluate(()=>window.idleTimers),0);
    assert.equal(await edit.evaluate(()=>window.preparations),2);
    await edit.tap("#close");
    assert.equal(await frames.count(),2);
    assert(await edit.evaluate(()=>!window.editSpare.isConnected));
    await edit.tap("#remix");
    await edit.fill("#code",game+"\n// edit");
    await edit.evaluate(()=>window.spare=document.querySelectorAll("iframe")[2]);
    await run(edit);
    await hideAndReturn();
    assert.equal(await frames.count(),2);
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
    await edit.evaluate(()=>{
        window.editMessages=[];
        window.oldSpare=document.querySelectorAll("iframe")[2];
    });
    edit.once("dialog",dialog=>dialog.accept());
    await edit.setInputFiles("#file",{name:"New.swift",mimeType:"text/plain",buffer:Buffer.from(game)});
    await edit.getByText("Review and run",{exact:true}).waitFor();
    await edit.waitForFunction(()=>window.editMessages.length>0);
    await hideAndReturn();
    assert.equal(await frames.count(),3);
    assert(await edit.evaluate(()=>!window.oldSpare.isConnected));
    assert.deepEqual(await edit.evaluate(()=>window.editMessages),[["bytes"]]);
    await edit.evaluate(()=>window.reviewFrame=document.querySelectorAll("iframe")[2]);
    await run(edit);
    assert(await edit.evaluate(()=>window.reviewFrame.isConnected));
    assert.equal(await edit.evaluate(()=>window.editMessages.filter(m=>m.includes("bytes")).length),1);
    await edit.close();
    console.log("One empty frame across Undo, Redo and visibility changes, released or reused on exit");

    // Hold the verified digest in flight during review. Closing or
    // replacing a selection must drop the old frame. An immediate Run
    // should join the pending request without sending unverified bytes.
    const review = await open("");
    await review.evaluate(()=>{
        const digest=crypto.subtle.digest.bind(crypto.subtle);
        const post=MessagePort.prototype.postMessage;
        const timer=window.setTimeout;
        window.messages=[];
        window.digests=[];
        crypto.subtle.digest=(...args)=>new Promise(resolve=>digests.push(()=>resolve(digest(...args))));
        MessagePort.prototype.postMessage=function(data,...args) {
            messages.push(Object.keys(data));
            return post.call(this,data,...args);
        };
        window.setTimeout=(fn,ms,...args)=>{
            if (ms===30000) window.expire=fn;
            return timer(fn,ms,...args);
        };
    });
    async function pick(n) {
        if (n>1) review.once("dialog",dialog=>dialog.accept());
        await review.setInputFiles("#file",{name:"File"+n+".swift",mimeType:"text/plain",buffer:Buffer.from(counter)});
        await review.waitForFunction(n=>digests.length===n,n);
        assert.equal(await review.locator("iframe").count(),3);
    }
    await review.tap("#source");
    await pick(1);
    await review.tap("#close");
    assert.equal(await review.locator("iframe").count(),2);
    await review.tap("#source");
    await pick(2);
    await review.evaluate(()=>window.expire());
    assert.equal(await review.locator("iframe").count(),2);
    await pick(3);
    await review.evaluate(()=>window.abandoned=document.querySelectorAll("iframe")[2]);
    await pick(4);
    assert(await review.evaluate(()=>!window.abandoned.isConnected));
    await review.tap("#run");
    assert(await review.isDisabled("#run"));
    await review.evaluate(()=>digests.slice(0,3).forEach(release=>release()));
    assert.deepEqual(await review.evaluate(()=>messages),[]);
    await review.evaluate(()=>digests[3]());
    await review.waitForSelector("#editor[hidden]",{state:"attached"});
    assert.equal(await review.evaluate(()=>digests.length),4);
    assert.deepEqual(await review.evaluate(()=>messages.map(keys=>keys[0])),["bytes","source","wasm"]);
    assert.equal(await review.locator("iframe").count(),2);
    await review.close();
    console.log("File review cancels stale frames and Run joins the verified compiler before sending Swift");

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
