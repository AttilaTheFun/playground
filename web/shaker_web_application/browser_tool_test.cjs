// Offline proof with the real app, IDB workspace, package and Wasm worker.
// Supply the staged site and the Palette ZIP packed by the CLI. Optional
// inputs are a screenshot directory and the original project folder.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { chromium } = require("playwright-core");

const site = path.resolve(process.argv[2]);
const zip = path.resolve(process.argv[3]);
const editor = fs.readFileSync(path.join(__dirname, "../../tests/tool_wasm/PhotoTools/Editor.swift"), "utf8");

// Check every pixel before the retained mirror effect. A provider must be
// granted the unmodified input, not the image from the rendered canvas.
function checkImage(source) {
  assert.match(source, /\.mirror,/);
  const match = source.match(/\.rgb\(width: 48, height: 32, base64: "([^"]+)"\)/);
  assert(match);
  const rgb = Buffer.from(match[1], "base64");
  assert.equal(rgb.length, 48 * 32 * 3);
  for (let y = 0; y < 32; y++) {
    for (let x = 0; x < 48; x++) {
      const red = Math.floor(255 * (78 - x - y) / 78);
      const blue = Math.floor(255 * (x + y) / 78);
      const gray = Math.round(0.2126 * red + 0.0722 * blue);
      const p = 3 * (48 * y + x);
      assert(rgb[p] === gray && rgb[p + 1] === gray && rgb[p + 2] === gray);
    }
  }
}

// A guest can use fresh randomness each time it runs. Keep the first Tint
// proof untouched, then vary just the returned pixels for one more preview.
// The app must commit that exact reply and never request a second transform.
async function keepPreview({page, text, review, inspect, preview, grants, writes}) {
  await review();
  await inspect();
  await page.evaluate(() => {
    const post = Worker.prototype.postMessage;
    Worker.prototype.postMessage = function (message) {
      if (message.phase === "tool") {
        Worker.prototype.postMessage = post;
        const receive = this.onmessage;
        this.onmessage = function (event) {
          const data = event.data;
          const headerLength = new DataView(data.buffer, data.byteOffset).getUint32(0, true);
          const bmp = data.subarray(4 + headerLength);
          const pixels = bmp.subarray(54);
          if (bmp[0] !== 66 || bmp[1] !== 77 || pixels.length !== 48 * 32 * 3) throw Error("Expected 48×32 BMP");
          window.previewPixels = Array.from(crypto.getRandomValues(pixels));
          return receive.call(this, event);
        };
      }
      return post.apply(this, arguments);
    };
  });
  await preview();
  const sent = await grants();
  const before = await writes();
  const pixels = Buffer.from(await page.evaluate(() => window.previewPixels));
  // BMP stores BGR triples from bottom to top. Reversing the whole buffer
  // gives the mirrored RGB image after the recipe's single retained effect.
  const mirrored = Buffer.from(pixels).reverse(), input = Buffer.alloc(pixels.length);
  for (let y = 0; y < 32; y++) {
    for (let x = 0; x < 48; x++) {
      const p = (48 * y + x) * 3;
      mirrored.copy(input, (48 * y + 47 - x) * 3, p, p + 3);
    }
  }
  const saved = async (count, expected) => {
    await page.waitForFunction(n => window.writes.length >= n, before.length + count);
    const edits = await writes();
    assert.equal(edits.length, before.length + count);
    const value = edits.at(-1).value;
    const rgb = [...value.matchAll(/\.rgb\(width: 48, height: 32, base64: "([^"]+)"\)/g)];
    assert.deepEqual(rgb.map(x => x[1]), expected.map(bytes => bytes.toString("base64")));
    assert.deepEqual(await grants(), sent, "applying, freezing and flattening must reuse the preview");
    return value;
  };
  await text("Use Result").click();
  assert.match(await saved(1, [input]), /\.mirror,/);
  await text("Freeze").click();
  assert.match(await saved(2, [input, mirrored]), /frozen: \.rgb/);
  await text("Flatten…").click();
  await text("Flatten").click();
  const flattened = await saved(3, [mirrored]);
  assert.match(flattened, /effects: \[\],\s+frozen: nil/);
  await text("Freeze").waitFor();
  return flattened;
}

async function check() {
  const browser = await chromium.launch({ executablePath: process.env.CHROMIUM });
  const page = await browser.newPage({ viewport: { width: 1280, height: 900 }, serviceWorkers: "block" });
  const errors = [], origin = "https://shaker.invalid";
  page.setDefaultTimeout(15_000);
  page.on("pageerror", error => errors.push(error.message));
  await page.route("**/*", route => {
    const request = route.request(), url = new URL(request.url());
    const file = url.pathname.slice(1) || "index.html";
    if (url.origin !== origin || file.includes("..") || request.method() !== "GET" || request.postData() != null) {
      errors.push("Unexpected request " + file);
      return route.abort();
    }
    const asset = path.join(site, file);
    return fs.existsSync(asset) ? route.fulfill({ path: asset }) : route.fulfill({ status: 404, body: "" });
  });
  await page.addInitScript(() => {
    window.grants = [];
    window.writes = [];
    const post = Worker.prototype.postMessage;
    Worker.prototype.postMessage = function (message) {
      if (message.phase === "tool") {
        const bytes = message.input;
        if (!(bytes instanceof Uint8Array) || !(message.module instanceof Uint8Array)) throw Error("Expected binary tool inputs");
        const length = new DataView(bytes.buffer, bytes.byteOffset).getUint32(0, true);
        const header = JSON.parse(new TextDecoder().decode(bytes.subarray(4, 4 + length)));
        window.grants.push({ header, size: bytes.length - 4 - length });
      }
      return post.apply(this, arguments);
    };
    const put = IDBObjectStore.prototype.put;
    IDBObjectStore.prototype.put = function (value, key) {
      if (this.name === "sources" && Array.isArray(key)) window.writes.push({ value, key });
      return put.apply(this, arguments);
    };
    // Simulate an independent tab. Do not count its write as a local edit.
    window.peerSave = async ({slot, before, after}) => {
      const [folder] = window.writes[0].key;
      const db = await new Promise((resolve, reject) => {
        const open = indexedDB.open("shaker-folders", 1);
        open.onsuccess = () => resolve(open.result);
        open.onerror = reject;
      });
      const tx = db.transaction("sources", "readwrite");
      const store = tx.objectStore("sources");
      const current = store.get([folder, slot]);
      current.onsuccess = () => {
        if (slot === 2) {
          // Change one byte near the end of Tint.wasm without changing
          // the size or header. A second call restores the same module.
          const alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
          before = current.result;
          const index = alphabet.indexOf(before.at(-8));
          if (index < 0) return tx.abort();
          after = before.slice(0, -8) + alphabet[index ^ 1] + before.slice(-7);
        }
        if (current.result !== before || before === after) return tx.abort();
        put.call(store, after, [folder, slot]);
      };
      await new Promise((resolve, reject) => { tx.oncomplete = resolve; tx.onabort = reject; });
      db.close();
    };
  });
  const capture = async name => {
    if (!process.argv[4]) return;
    fs.mkdirSync(process.argv[4], { recursive: true });
    await page.screenshot({ path: path.join(process.argv[4], name + ".png") });
  };
  const text = name => page.getByText(name, { exact: true }).first();
  const action = name => page.getByLabel(name, { exact: true }).first();
  const review = async () => {
    await page.getByRole("button", { name: /Package Tools/ }).click();
    await text("Fade to Gray").click();
    await text("Resources/PhotoTools/Tint.wasm").waitFor();
    await text("Inspect Controls").scrollIntoViewIfNeeded();
  };
  const inspect = async () => {
    await text("Inspect Controls").click();
    await text("Amount").waitFor();
    await text("0.75").waitFor();
  };
  const preview = async () => {
    await text("Preview").click();
    await text("Use Result").waitFor();
    await text("Use Result").scrollIntoViewIfNeeded();
  };
  const grants = () => page.evaluate(() => window.grants);
  const writes = () => page.evaluate(() => window.writes);
  const peerSave = (slot, before, after) => page.evaluate(edit => window.peerSave(edit), {slot, before, after});
  const changed = text("The project changed. Close the editor and reopen it to review this tool again.");
  try {
    await page.goto(origin);
    await action("Project Options").click();
    const picker = page.waitForEvent("filechooser");
    await text("Open Swift ZIP…").click();
    await (await picker).setFiles(zip);
    await page.getByText("Content", { exact: true }).nth(1).click();
    await text("Sunset").click();
    await review();
    const source = await action("Code").inputValue();
    assert.match(source, /\.gradient\(/);
    assert.deepEqual(await grants(), [], "discovery does not instantiate the guest");
    await capture("review");
    await inspect();
    const [first] = await grants();
    assert.equal(first.header.action, "inspect");
    assert.equal(first.header.id, "PhotoTools.Tint");
    assert.equal(first.size, 0);
    assert.deepEqual(first.header.values, {});
    await capture("inspector");
    await page.getByRole("slider").press("End");
    await text("1.0").waitFor();
    await preview();
    const sent = await grants();
    assert.equal(sent.length, 2);
    const { header, size } = sent[1];
    assert.equal(header.action, "process");
    assert.equal(header.id, first.header.id);
    assert.notEqual(header.generation, first.header.generation);
    assert.equal(header.type, "RGBImage");
    assert.equal(header.length, 54 + 48 * 32 * 3);
    assert.equal(size, header.length);
    assert.deepEqual(header.values, { amount: "1.0" });
    assert.deepEqual(await writes(), [], "preview cannot save changes");
    await capture("preview");
    await text("Use Result").click();
    await action("Undo").waitFor();
    await text("Embedded RGB image").waitFor();
    const applied = await writes();
    assert.equal(applied.length, 1);
    assert.equal(applied[0].key[1], 3);
    const updated = await action("Code").inputValue();
    assert.equal(applied[0].value, updated);
    checkImage(updated);
    await capture("applied");
    await action("Undo").click();
    await text("Gradient").waitFor();
    await action("Redo").waitFor();
    assert.equal(await action("Code").inputValue(), source);
    const undone = await writes();
    assert.deepEqual(undone, [applied[0], { key: applied[0].key, value: source }]);
    await capture("undo");
    const flattened = await keepPreview({page, text, review, inspect, preview, grants, writes});

    // A local edit can change the recipe while the result is still open.
    // Keep the review visible and explain why that result cannot be used.
    await review();
    await inspect();
    await preview();
    const preceding = await grants();
    await text("Add Effect").click();
    await text("Invert").click();
    await changed.waitFor();
    assert.equal(await text("Use Result").count(), 0);
    assert.match((await writes()).at(-1).value, /\.invert/);
    assert.deepEqual(await grants(), preceding);
    await text("Close").click();
    await action("Undo").click();
    await action("Redo").waitFor();
    assert.equal((await writes()).at(-1).value, flattened);
    const committed = await writes();

    // Neither the reviewed image nor a project write is granted after a
    // different tab changes even one byte of the selected module.
    for (const operation of ["Preview", "Use Result"]) {
      await review();
      await inspect();
      if (operation === "Use Result") await preview();
      const sent = await grants();
      await peerSave(2);
      await text(operation).click();
      await changed.waitFor();
      assert.deepEqual(await grants(), sent, "a changed module cannot receive another input");
      assert.deepEqual(await writes(), committed, "a changed module cannot contribute an edit");
      await text("Close").click();
      await peerSave(2);
    }

    // Slot 0 holds Editor.swift and slot 3 holds Sunset.swift in this ZIP.
    await review();
    await inspect();
    const renamed = editor.replace("Fade to Gray", "Revised Tool");
    await peerSave(0, editor, renamed);
    const before = await grants();
    await text("Preview").click();
    await changed.or(text("Use Result")).waitFor();
    assert.deepEqual(await grants(), before, "a changed registration must not receive the image");
    await changed.waitFor();
    await capture("registration-changed");
    await text("Close").click();
    await peerSave(0, renamed, editor);
    await review();
    await page.setViewportSize({ width: 390, height: 844 });
    await inspect();
    await preview();
    await capture("phone-preview");
    await peerSave(3, flattened, source);
    await text("Use Result").click();
    await changed.waitFor();
    assert.deepEqual(await writes(), committed, "the peer's recipe cannot be overwritten");
    await capture("source-changed");
    if (process.argv[5]) {
      await page.setViewportSize({ width: 1280, height: 900 });
      await text("Done").click();
      const sent = await grants();
      await action("Project Options").click();
      const chooser = page.waitForEvent("filechooser");
      await text("Open…").click();
      await (await chooser).setFiles(path.resolve(process.argv[5]));
      await page.getByText("Content", { exact: true }).nth(2).click();
      await page.getByText("Sunset", { exact: true }).last().click();
      await page.getByRole("button", { name: /Package Tools/ }).click();
      await text("Fade to Gray").click();
      await text("Open a Swift ZIP to include the module. Browser folder imports include only Swift files.")
        .scrollIntoViewIfNeeded();
      assert.equal(await text("Inspect Controls").count(), 0);
      assert.deepEqual(await grants(), sent);
      await capture("swift-folder");
    }
    assert.deepEqual(errors, []);
    console.log("Palette ZIP passed discovery, inspect, preview, 1536 pixels, apply, undo, random preview through freeze/flatten and stale review.");
  } catch (error) {
    await capture("failure");
    console.error(errors, (await page.locator("body").innerText()).slice(-900));
    throw error;
  } finally {
    await browser.close();
  }
}
check().catch(error => { console.error(error); process.exitCode = 1; });
