// Run inside Player.cjs's loopback origin. Only real Swift and the pinned
// compiler enter the production worker.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const {gzipSync} = require("node:zlib");

async function compareNative(page,source,taps=[]) {
    if (!process.env.SHAKER_CLI) return;
    const {execFileSync} = require("node:child_process");
    const path = require("node:path");
    const dir = fs.mkdtempSync(path.join(require("node:os").tmpdir(),"shaker-screen-"));
    try {
        const file = path.join(dir,"Main.swift");
        fs.writeFileSync(file,source);
        const native = JSON.parse(execFileSync(process.env.SHAKER_CLI,
            ["run",file,...taps.flatMap(tap=>["--tap",tap])]));
        const labels = await page.locator("#screen").evaluate(root => {
            const texts = [], walker = document.createTreeWalker(root,NodeFilter.SHOW_TEXT);
            while (walker.nextNode()) {
                const node = walker.currentNode;
                if (!node.parentElement.closest("button")) texts.push(node.textContent);
            }
            return texts;
        });
        const buttons = await page.locator("#screen button").evaluateAll(nodes=>
            nodes.map(b=>({id:b.dataset.nodeId,label:b.textContent})));
        assert.deepEqual(native.buttons.map(({id,label})=>({id,label})),buttons);
        if (native.title && labels[0]===native.title) labels.shift();
        assert.deepEqual(native.labels,labels);
        assert((await page.innerText("#build")).endsWith(native.wasmBytes+" B Wasm"));
        console.log("Matched FTLS screen",native.screen,"labels, button IDs and Wasm size after",taps.length,"taps");
    } finally { fs.rmSync(dir,{recursive:true,force:true}); }
}

module.exports = async function screens(open) {
    const link = text => "#swift="+gzipSync(text).toString("base64url");
    if (process.env.COUNTER) {
        const source = fs.readFileSync(process.env.COUNTER,"utf8");
        const page = await open(link(source));
        const tap = () => page.tap("#screen button");
        await compareNative(page,source);
        await tap();
        await page.getByText("Tapped 1 times").waitFor();
        await compareNative(page,source,["Tap me"]);
        await page.tap("#remix");
        const changed = source.replace("count = 0","count = 28").replace("+= 1","+= 3");
        await page.fill("#code",changed);
        await page.tap("#run");
        await page.getByText("Tapped 1 times").waitFor();
        await tap();
        await page.getByText("Tapped 4 times").waitFor();
        await page.tap("#remix");
        await page.fill("#code","import SwiftUI\nfunc broken(");
        await page.tap("#run");
        await page.waitForSelector("#error:visible");
        await page.tap("#close");
        await tap();
        await page.getByText("Tapped 7 times").waitFor();
        assert(await page.isDisabled("#share"));
        await page.tap("#remix");
        await page.fill("#code",changed);
        await page.tap("#close");
        await page.tap("#share");
        await page.waitForSelector("dialog[open]");
        const copy = await open(new URL(await page.inputValue("#link")).hash);
        assert.equal(await copy.inputValue("#code"),changed);
        await copy.getByText("Tapped 28 times").waitFor();
        await copy.close();
        await page.close();
        console.log("Counter template passed compatible edit, diagnostic recovery and share");
    }

    const shapes = String.raw`import SwiftUI
struct Pattern: View {
    @State private var active = false
    var body: some View {
        VStack {
            Rectangle().fill(Color.black).frame(height: 1)
            RoundedRectangle(cornerRadius: 10).fill(Color(red: 0.15, green: 0.3, blue: 0.8))
            Circle().fill(Color(red: 0.9, green: 0.2, blue: 0.1)).frame(width: 32, height: 32)
            Capsule().fill(Color.black.opacity(0.25))
            Ellipse().fill(Color(red: 0.15, green: 0.3, blue: 0.8))
            if active { Text("Active").background(Color.white) }
            Button("Toggle") { active = !active }
        }.background(Color.white)
    }
}`;
    const pattern = await open(link(shapes));
    const bounds = await pattern.locator(".swift-shape").evaluateAll(nodes=>
        nodes.map(el=>[el.clientWidth,el.clientHeight,el.style.backgroundColor]));
    assert.equal(bounds.length,5);
    assert(bounds[0][0]>0 && bounds[0][1]===1);
    assert.deepEqual(bounds[2].slice(0,2),[32,32]);
    assert.equal(bounds[3][2],"rgba(0, 0, 0, 0.25)");
    await pattern.tap("#screen button");
    await pattern.getByText("Active").waitFor();
    await compareNative(pattern,shapes,["Toggle"]);
    await pattern.close();

    // A 70 × 60 child in a 32 × 48 frame overflows by 38 and 12.
    // Match Isomer's alignedRect on both axes, including negative offsets.
    const placements = [
        ["topLeading",0,0], ["top",-19,0], ["topTrailing",-38,0],
        ["leading",0,-6], ["center",-19,-6], ["trailing",-38,-6],
        ["bottomLeading",0,-12], ["bottom",-19,-12], ["bottomTrailing",-38,-12]
    ];
    const frames = placements.map(([alignment]) => `
        ZStack {
            Rectangle().fill(Color.black).frame(width: 70, height: 60)
        }.frame(width: 32, height: 48, alignment: .${alignment})`);
    const grid = await open(link(`import SwiftUI
struct Positions: View {
    @State private var active = false
    var body: some View {
        VStack { ${frames.join("\n")} }
    }
}`));
    const rectangles = await grid.locator(".swift-screen > div > div").evaluateAll(nodes =>
        nodes.map(node => {
            const frame = node.getBoundingClientRect();
            const shape = node.querySelector(".swift-shape").getBoundingClientRect();
            return [frame.width,frame.height,shape.width,shape.height,shape.x-frame.x,shape.y-frame.y];
        }));
    assert.deepEqual(rectangles,placements.map(([,x,y]) => [32,48,70,60,x,y]));
    await grid.close();

    const state = "@State private var count = 0\n    @State private var ready = false";
    const probe = String.raw`import SwiftUI
import Isomer
import Observation
@main
struct DemoApp: App {
    var body: some Scene { WindowGroup { NavigationStack { Meter() }.preferredColorScheme(.light) } }
}
struct Meter: View {
    ${state}
    var body: some View {
        VStack(spacing: 8) {
            Text("Score \(count) \(ready ? "yes" : "no")")
            if ready { Text(verbatim: "Done") } else { Text(verbatim: "Wait") }
            Button("Next") { ready = !ready; count += 1 }
        }
    }
}`;
    // Submit the edit in the same browser task as the tap. The worker
    // cannot have delivered its result yet. A reload or diagnostic must
    // preserve the action once, under the rules of the original Swift.
    const racing = await open(link(probe));
    async function tapAndRun(source) {
        await racing.evaluate(text => {
            document.querySelector("#screen button").click();
            document.querySelector("#remix").click();
            const field = document.querySelector("#code");
            field.value = text;
            field.dispatchEvent(new Event("input",{bubbles:true}));
            document.querySelector("#run").click();
        },source);
        await racing.waitForFunction(()=>!document.querySelector("#run").disabled);
    }
    const triple = probe.replace("+= 1","+= 3");
    await tapAndRun(triple);
    await racing.getByText("Score 1 yes",{exact:true}).waitFor();
    assert(await racing.isHidden("#error"));
    await tapAndRun("import SwiftUI\nfunc broken(");
    await racing.waitForSelector("#error:visible");
    assert.match(await racing.innerText("#build"),/retained/);
    await racing.tap("#close");
    await racing.getByText("Score 4 no",{exact:true}).waitFor();
    await tapAndRun(probe);
    await racing.getByText("Score 7 yes",{exact:true}).waitFor();
    await racing.tap("#screen button");
    await racing.getByText("Score 8 no",{exact:true}).waitFor();
    assert.equal(await racing.locator("iframe").count(),2);

    // A hung action must not hold Run hostage. Let the real action execute
    // but withhold its reply from the host. Keep the channel's own timer,
    // compiler, candidate and all subsequent input on their normal paths.
    const before = await racing.evaluate(async () => {
        const {Player} = await import("./runtime.js");
        const tap = Player.prototype.tap;
        const send = MessagePort.prototype.postMessage;
        window.stalledTap = {sent:0, replies:0, error:""};
        Player.prototype.tap = async function(...args) {
            Player.prototype.tap = tap;
            try { return await tap.apply(this,args); }
            catch (error) { window.stalledTap.error = error.message; throw error; }
        };
        MessagePort.prototype.postMessage = function(message,...args) {
            if (message?.event && message.previous) {
                MessagePort.prototype.postMessage = send;
                window.stalledTap.sent++;
                this.onmessage = () => { window.stalledTap.replies++; };
            }
            return send.call(this,message,...args);
        };
        return performance.getEntriesByName("shaker:ready").length;
    });
    await tapAndRun(triple);
    const stalled = await racing.evaluate(() => window.stalledTap);
    assert.equal(stalled.sent,1);
    assert.equal(stalled.replies,1);
    assert.match(stalled.error,/worker timed out/i);
    assert.equal(await racing.evaluate(()=>performance.getEntriesByName("shaker:ready").length),before+1);
    assert(await racing.isHidden("#error"));
    assert(await racing.isEnabled("#share"));
    assert.equal(await racing.locator("iframe").count(),2);
    await racing.getByText("Score 8 no",{exact:true}).waitFor();
    await racing.tap("#screen button");
    await racing.getByText("Score 11 yes",{exact:true}).waitFor();
    console.log("Run recovered after an unanswered tap and kept the last confirmed state");
    await racing.close();

    const page = await open(link(probe));
    await require("./SnapshotCases.cjs")(page);
    await require("./Lists.cjs")(page);
    const tap = () => page.tap("#screen button");
    const edit = async text => {
        await page.tap("#remix");
        await page.fill("#code",text);
        await page.tap("#run");
        await page.waitForFunction(()=>!document.querySelector("#run").disabled);
    };
    assert(await page.isVisible("#approximate"));
    const button = page.locator("#screen button");
    await button.focus();
    for (const [key,expected] of [["Enter","Score 1 yes"],["Space","Score 2 no"]]) {
        await page.keyboard.press(key);
        await page.getByText(expected).waitFor();
        assert(await button.evaluate(element=>element===document.activeElement));
    }
    await page.reload();
    await button.waitFor();
    await page.evaluate(()=>{ window.oldButton = document.querySelector("#screen button"); });
    await tap();
    await page.getByText("Score 1 yes").waitFor();
    await page.getByText("Done").waitFor();
    await compareNative(page,probe,["Next"]);
    const reordered = probe.replace(state,state.split("\n    ").reverse().join("\n    "));
    await edit(reordered);
    await page.getByText("Score 1 yes").waitFor();
    await page.evaluate(()=>window.oldButton.click());
    await tap();
    await page.getByText("Score 2 no").waitFor();
    const hostile = reordered.replace("Wait","<img src=/probe>");
    await edit(hostile);
    await page.getByText("<img src=/probe>").waitFor();
    assert.equal(await page.locator("img").count(),0);
    const names = reordered.replaceAll("count","temporary").replaceAll("ready","count").replaceAll("temporary","ready");
    await edit(names);
    await page.waitForSelector("#error:visible");
    assert.match(await page.innerText("#error"),/type/);
    await page.tap("#close");
    await tap();
    await page.getByText("Score 3 yes").waitFor();
    await edit(names);
    await page.waitForSelector("#reset:visible");
    await page.fill("#code","import SwiftUI\nfunc broken(");
    assert(await page.isHidden("#reset"));
    await page.tap("#run");
    await page.waitForSelector("#error:visible");
    assert(await page.isHidden("#reset"));
    await page.fill("#code",names);
    await page.tap("#run");
    await page.tap("#reset");
    await page.getByText("Score 0 no").waitFor();
    await tap();
    await page.getByText("Score 1 yes").waitFor();
    assert.equal(await page.inputValue("#code"),names);
    assert(await page.isEnabled("#share"));

    // Toggle before the overflowing addition. A failed call cannot publish
    // the first assignment, even if the candidate cell is already written.
    const overflow = probe.replaceAll("Meter","Overflow").replace("count = 0","count = 2147483647");
    await edit(overflow);
    await page.getByText("Score 2147483647 no").waitFor();
    await tap();
    await page.waitForSelector("#error:visible");
    assert.match(await page.innerText("#error"),/trapped/);
    await edit(overflow.replace("+= 1","-= 1"));
    await page.getByText("Score 2147483647 no").waitFor();
    await tap();
    await page.getByText("Score 2147483646 yes").waitFor();
    assert.equal(await page.locator("iframe").count(),2);
    await page.close();
    console.log("SwiftUI state reorder, stale taps, literal text and atomic recovery passed");
};
