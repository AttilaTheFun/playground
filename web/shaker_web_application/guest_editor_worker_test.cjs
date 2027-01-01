// Offline worker lifetime and limit tests. No SDK, application or guest builds.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { chromium } = require("playwright-core");

function number(n) {
  return n < 128 ? [n] : [128 | (n & 127), ...number(n >>> 7)];
}
const list = items => [...number(items.length), ...items.flat()];
const name = text => list([...Buffer.from(text)]);
const section = (tag, items) => [tag, ...list(list(items))];

// The optional arguments are a module built by shaker build-tool and
// messages from //tests/tool_wasm:prove. Compare framing and binary
// payloads exactly, ignoring only JSON object key order.
async function replayTool(page, modulePath, proofPath) {
  const module = fs.readFileSync(modulePath).toString("base64");
  const proof = JSON.parse(fs.readFileSync(proofPath, "utf8"));
  assert.equal(proof.length, 4);
  function decode(text) {
    const bytes = Buffer.from(text, "base64");
    const start = 4 + bytes.readUInt32LE();
    const header = JSON.parse(bytes.subarray(4, start).toString("utf8"));
    const payload = bytes.subarray(start);
    assert.equal(payload.byteLength, header.length);
    return {header, payload};
  }
  for (const [index, {input, expected}] of proof.entries()) {
    const output = await page.evaluate(([token, bytes, value]) => guest.tool(token, unpack(bytes), unpack(value), 10000),
      ["portable-" + index, module, input]);
    assert.ok(output && output !== "!timeout", "Tool call failed at " + index);
    assert.deepEqual(decode(output), decode(expected));
  }
  console.log("The editor worker matched WasmKit’s schema and three complete RGB images.");
}

// Minimal ABI fixture with a one-byte panel. The real application would
// reject its payload as unsupported. Here we test only the JS transport.
function moduleBytes({ tool = false, memory = tool ? [1, 66, 66] : [1, 2, 2],
                       table, extra, loop, trap, wrongType, accepted = 1 } = {}) {
  const i = 127, d = 124;
  const type = (args, results = []) => [96, ...list(args), ...list(results)];
  const types = [type([]), type([i], [i]), type([i]), type([i, i], [i]), type([d, d]),
    type([i, i, i, i]), type([i, i, i], [i])];
  const imports = [[...name("iso_hot"), ...name("render_tree"), 0, 5]];
  if (extra) imports.push([...name("wasi_snapshot_preview1"), ...name(extra), 0, 0]);
  const forever = [3, 64, 12, 0, 11];
  const body = tool ? [
    ["_initialize", 0, trap ? [0] : []],
    ["shaker_tool_alloc", 1, [65, 1]],
    ["shaker_tool_call", wrongType ? 3 : 6, loop ? [...forever, 65, 0] : accepted ? [32, 1] : [65, 0]],
  ] : [
    ["_initialize", 0, loop === "start" ? forever : trap ? [0] : []],
    ["iso_hot_alloc", 1, [65, 1]], ["iso_hot_free", 2, []],
    ["iso_hot_start", wrongType ? 0 : 4, []],
    ["iso_hot_render", 0, [65, 0, 65, 1, 65, 0, 65, 0, 16, 0]],
    ["iso_hot_event", 5, loop === "event" ? forever : []],
    ["shaker_editor_load", 3, [65, accepted]], ["shaker_editor_change", 3, [65, 0]],
  ];
  const bytes = Buffer.from([
    0, 97, 115, 109, 1, 0, 0, 0,
    ...section(1, types), ...section(2, imports), ...section(3, body.map(row => row[1])),
    ...(table ? section(4, [[112, ...table]]) : []), ...section(5, [memory]),
    ...section(7, [[...name("memory"), 2, 0],
      ...body.map(([key], index) => [...name(key), 0, index + imports.length])]),
    ...section(10, body.map(([, , code]) => list([0, ...code, 11]))),
  ]);
  assert(WebAssembly.validate(bytes), "fixture must be valid WebAssembly");
  return bytes;
}

async function test() {
  const browser = await chromium.launch({ executablePath: process.env.CHROMIUM });
  const page = await browser.newPage({ serviceWorkers: "block" });
  const origin = "https://shaker.invalid";
  const errors = [];
  page.on("pageerror", error => errors.push(error.message));
  await page.route("**/*", route => {
    const url = new URL(route.request().url());
    if (url.origin !== origin) return route.abort();
    if (url.pathname === "/") return route.fulfill({
      contentType: "text/html",
      body: '<script type="module">import {createGuestEditor} from "./guest_editor.js";' +
        'window.guest=createGuestEditor();</script><button onclick="guest.choose(key)">Choose</button>',
    });
    if (!["/guest_editor.js", "/guest_editor_worker.js"].includes(url.pathname)) return route.abort();
    return route.fulfill({ path: path.join(__dirname, url.pathname.slice(1)) });
  });
  let serial = 0;
  async function pick(options) {
    const key = String(++serial);
    const buffer = moduleBytes(options);
    await page.evaluate(id => window.key = id, key);
    const chooser = page.waitForEvent("filechooser");
    await page.getByRole("button").click();
    await (await chooser).setFiles({ name: "Test.wasm", mimeType: "application/wasm", buffer });
    const receipt = JSON.parse(await page.evaluate(() => guest.receipt(key)));
    assert.equal(receipt.size, buffer.length);
    assert.match(receipt.digest, /^[a-f0-9]{64}$/);
    return key;
  }
  const open = (ms = 1500) => page.evaluate(ms => guest.open(key, "session", "e30=", ms), ms);
  const activate = token => page.evaluate(token => guest.activate(token, "n.tap", ""), token);
  const tool = (options = {}, timeout = 1500) => page.evaluate(
    ([data, ms]) => guest.tool("value", unpack(data), unpack("AAEC/w=="), ms),
    [moduleBytes({ tool: true, ...options }).toString("base64"), timeout]);
  try {
    await page.goto(origin);
    await page.evaluate(() => {
      window.unpack = text => {
        if (Uint8Array.fromBase64) return Uint8Array.fromBase64(text);
        const bytes = atob(text), result = new Uint8Array(bytes.length);
        for (let i = 0; i < bytes.length; i++) result[i] = bytes.charCodeAt(i);
        return result;
      };
    });
    const old = await pick();
    assert.equal(await open(), "AA==");
    assert.equal(await activate("stale"), "");
    assert.equal(await activate("session"), "unchanged");
    assert.equal(await activate("session"), "");
    await pick();
    assert.equal(await page.evaluate(id => guest.open(id, "session", "e30=", 1000), old), "");
    assert.equal(await open(), "AA==");
    await page.evaluate(() => guest.release(key));
    assert.equal(await activate("session"), "");
    assert.equal(await open(), "");
    await pick({ accepted: 0 });
    assert.equal(await open(), "!declined");
    assert.equal(await activate("session"), "");
    for (const options of [
      { memory: [0, 2] }, { memory: [1, 2, ...number(2049)] }, { memory: [3, 2, 2] },
      { table: [0, 1] }, { table: [1, 1, ...number(200001)] }, { extra: "sock_send" },
      { wrongType: true }, { trap: true }, { accepted: 2 },
    ]) {
      await pick(options);
      assert.equal(await open(), "", JSON.stringify(options));
    }
    for (const loop of ["start", "event"]) {
      await pick({ loop });
      const start = Date.now();
      const result = await open(300);
      if (loop === "event") {
        assert.equal(result, "AA==");
        assert.equal(await activate("session"), "");
      } else assert.equal(result, "");
      assert(Date.now() - start < 2000);
      assert.equal(await activate("session"), "");
    }
    await pick({ loop: "start" });
    const interrupted = await page.evaluate(async () => {
      const start = performance.now();
      const pending = guest.open(key, "session", "e30=", 120000);
      setTimeout(() => guest.cancel(key), 100);
      return [await pending, performance.now() - start];
    });
    assert.equal(interrupted[0], "");
    assert(interrupted[1] < 2000);
    await pick();
    assert.equal(await open(), "AA==");
    assert.equal(await tool(), "AAEC/w==");
    const views = await page.evaluate(async data => {
      const from = unpack(data), larger = new Uint8Array(from.length + 2).fill(42);
      larger.set(from, 1);
      const module = larger.subarray(1, -1), input = larger.subarray(1, 5);
      const post = Worker.prototype.postMessage;
      const native = Uint8Array.prototype.toBase64;
      let lengths;
      Worker.prototype.postMessage = function (message) {
        lengths = [message.module.buffer.byteLength, message.input.buffer.byteLength];
        return post.apply(this, arguments);
      };
      try {
        if (native) Uint8Array.prototype.toBase64 = undefined;
        const reply = await guest.tool("views", module, input, 1500);
        const invalid = await guest.tool("bad", data, input, 1500);
        return [reply, ...lengths, larger.length, invalid];
      } finally {
        Worker.prototype.postMessage = post;
        if (native) Uint8Array.prototype.toBase64 = native;
      }
    }, moduleBytes({tool: true}).toString("base64"));
    const size = moduleBytes({tool: true}).length;
    assert.deepEqual(views, ["AGFzbQ==", size, 4, size + 2, ""], "only the selected bytes reach the worker");
    for (const options of [{ tool: false }, { memory: [1, 2, 2] }, { accepted: 0 },
      { extra: "sock_send" }, { wrongType: true }, { trap: true }]) {
      assert.equal(await tool(options), "", JSON.stringify(options));
    }
    assert.equal(await tool({loop: true}, 200), "!timeout");
    const endless = moduleBytes({tool: true, loop: true}).toString("base64");
    const canceled = await page.evaluate(async bytes => {
      const pending = guest.tool("busy", unpack(bytes), unpack("AAEC/w=="), 10000);
      const duplicate = await guest.tool("busy", unpack(bytes), unpack("AAEC/w=="), 10000);
      guest.cancelTool("busy");
      return [await pending, duplicate];
    }, endless);
    assert.deepEqual(canceled, ["", ""]);
    assert.equal(await tool(), "AAEC/w==");
    assert.equal(await activate("session"), "unchanged", "a canceled tool must not close the editor");
    if (process.argv.length > 2) await replayTool(page, process.argv[2], process.argv[3]);
    assert.deepEqual(errors, []);
    console.log("Worker ABI, memory, table, imports, trap, stale receipt, timeout and cancellation passed.");
  } finally { await browser.close(); }
}
test().catch(error => { console.error(error); process.exitCode = 1; });
