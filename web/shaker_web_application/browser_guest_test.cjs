// Offline browser proof. Pass the staged site and the directory containing
// the two reviewed Wasm files. No compiler or sibling modules in the client.
const assert = require("node:assert/strict");
const crypto = require("node:crypto");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { chromium } = require("playwright-core");

const site = path.resolve(process.argv[2]);
const modules = path.resolve(process.argv[3]);
const fixture = path.resolve(__dirname, "../../tests/editor_wasm/PixelBadge");
const source = "Sources/PixelBadge/Site.swift";
const original = fs.readFileSync(path.join(fixture, source), "utf8");
const check = async () => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "shaker-guest-"));
  const browser = await chromium.launch({ executablePath: process.env.CHROMIUM });
  const page = await browser.newPage({ viewport: { width: 1280, height: 900 }, serviceWorkers: "block" });
  page.setDefaultTimeout(10_000);
  const errors = [];
  page.on("pageerror", error => errors.push(error.message));
  const origin = "https://shaker.invalid";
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
    window.snapshots = [];
    window.events = [];
    window.writes = [];
    const post = Worker.prototype.postMessage;
    Worker.prototype.postMessage = function (message) {
      if (message.phase === "open" && message.snapshot instanceof Uint8Array) {
        window.snapshots.push(JSON.parse(new TextDecoder().decode(message.snapshot)));
      } else if (message.phase === "event") window.events.push(message.value);
      return post.apply(this, arguments);
    };
    const put = IDBObjectStore.prototype.put;
    IDBObjectStore.prototype.put = function (value, key) {
      if (this.name === "sources" && Array.isArray(key)) window.writes.push({ value, key });
      return put.apply(this, arguments);
    };
  });
  const capture = async name => {
    if (!process.argv[4]) return;
    fs.mkdirSync(process.argv[4], { recursive: true });
    await page.screenshot({ path: path.join(process.argv[4], name + ".png") });
  };
  const text = name => page.getByText(name, { exact: true }).first();
  const action = name => page.getByLabel(name, { exact: true }).first();
  const pick = async (label, file) => {
    const chooser = page.waitForEvent("filechooser");
    await text(label).click();
    await (await chooser).setFiles(file);
  };
  const editor = async (name, artifact) => {
    await action("Open With").click();
    await text(name + " · Heartbeat").click();
    await text("MosaicKit." + artifact).waitFor();
    assert.equal(await text("Run Once").count(), 0);
    const file = path.join(modules, artifact + ".wasm");
    const digest = crypto.createHash("sha256").update(fs.readFileSync(file)).digest("hex");
    await pick("Choose Wasm File…", file);
    await text("SHA-256 " + digest).waitFor();
    assert.equal(await page.getByRole("switch", { checked: true }).count(), 0);
  };
  const start = async (field, preview = false) => {
    await page.getByRole("switch", { name: new RegExp("^" + field + " ") }).click();
    await text(preview ? "Start Preview" : "Run Once").click();
  };
  const writes = () => page.evaluate(() => window.writes.map(x => x.value));
  const grants = () => page.evaluate(() => window.snapshots.map(snapshot => snapshot.fields));
  const staleReview = text("The project changed. No changes were applied. Reload, then use Open With to review the editor again.");
  // Simulate a second tab updating one exact input of this isolated ZIP.
  const peerSave = (slot, before, after) => page.evaluate(async ({slot, before, after}) => {
    const [folder] = window.writes.at(-1).key;
    const db = await new Promise(resolve => {
      const request = indexedDB.open("shaker-folders", 1);
      request.onsuccess = () => resolve(request.result);
    });
    const tx = db.transaction("sources", "readwrite");
    const store = tx.objectStore("sources");
    const source = store.get([folder, slot]);
    source.onsuccess = () => {
      if (source.result !== before) return tx.abort();
      store.put(after, [folder, slot]);
    };
    await new Promise((resolve, reject) => { tx.oncomplete = resolve; tx.onabort = reject; });
    db.close();
  }, {slot, before, after});
  const applyAndUndo = async expected => {
    const previous = await writes();
    await text("Apply to Swift").click();
    await action("Undo").click();
    await action("Redo").waitFor();
    assert.deepEqual(await writes(), [...previous, expected, original]);
    assert.equal(await action("Code").inputValue(), original);
  };
  try {
    // Use Shaker itself to create a deterministic Swift ZIP, then reopen it.
    for (const file of ["Package.swift", "Editor.swift", source,
                        "Sources/PixelBadge/Badge.swift", "Tests/PixelBadgeTests/BadgeTests.swift"]) {
      fs.mkdirSync(path.dirname(path.join(root, file)), { recursive: true });
      fs.copyFileSync(path.join(fixture, file), path.join(root, file));
    }
    await page.goto(origin);
    await action("Project Options").click();
    await pick("Open…", root);
    await text("Heartbeat").waitFor();
    const download = page.waitForEvent("download");
    await action("Download Swift ZIP").click();
    const zip = fs.readFileSync(await (await download).path());
    assert(zip.length < 8192);
    await action("Project Options").click();
    await pick("Open Swift ZIP…", { name: "PixelBadge.zip", mimeType: "application/zip", buffer: zip });
    await page.getByText("Heartbeat", { exact: true }).nth(1).click();
    await editor("Tile Studio", "MosaicEditor");
    await capture("permissions");
    assert.deepEqual(await grants(), []);
    // Deliberately choose a field supported only by the other editor.
    // Use the ordinary keyboard focus order to select and start.
    const wrong = page.getByRole("switch", { name: /^caption · Text/ });
    await wrong.focus();
    await page.keyboard.press("Space");
    await page.getByRole("switch", { checked: true }).waitFor();
    await page.keyboard.press("Tab");
    await page.keyboard.press("Tab");
    assert.equal(await page.evaluate(() => document.activeElement.innerText.trim()), "Start Preview");
    await page.keyboard.press("Enter");
    await text("The editor couldn’t use those values. Check the file and select only fields this editor supports.").waitFor();
    assert.deepEqual(await grants(), [{ caption: "Made by hand" }]);
    assert.equal(await page.getByRole("switch", { checked: true }).count(), 0);
    await capture("declined");
    await page.setViewportSize({ width: 320, height: 844 });
    await text("On (true)").scrollIntoViewIfNeeded();
    await capture("declined-phone");
    await page.setViewportSize({ width: 1280, height: 900 });
    const tiles = ".C.C./CGCCC/CCCCC/.CCC./..C..";
    const painted = "CG.C./CGCCC/CCCCC/.CCC./..C..";
    await start("tiles", true);
    await action("Row 1, column 1, navy").click();
    await action("Row 1, column 1, coral").waitFor();
    await action("Row 1, column 2, coral").click();
    await action("Row 1, column 2, gold").waitFor();
    await capture("tiles");
    for (const width of [390, 320, 1280]) {
      await page.setViewportSize({ width, height: 860 });
      const first = await action("Row 1, column 1, coral").boundingBox();
      const next = await action("Row 1, column 2, gold").boundingBox();
      assert(first && next && first.width >= 40 && first.height >= 40, "tile tap target");
      assert(Math.abs(first.width - first.height) < 2, "the grid cells must be square");
      assert(Math.abs(next.x - first.x - first.width) < 5, "spacing between cells");
      assert(first.x >= 0 && first.x + (next.x - first.x) * 4 + first.width <= width + 1,
             "all five columns fit at " + width);
      assert.equal(await page.evaluate(() => document.documentElement.scrollWidth), width);
      await capture("tiles-" + width);
    }
    assert.deepEqual((await grants()).slice(1), [{ tiles }, { tiles: "CC.C./CGCCC/CCCCC/.CCC./..C.." }, { tiles: painted }]);
    await text("Review Changes").click();
    await text('"' + painted + '"').waitFor();
    assert.deepEqual(await writes(), []);
    await applyAndUndo(original.replace(tiles, painted));
    await editor("Badge Caption", "CaptionEditor");
    await start("caption");
    const field = page.getByPlaceholder("Caption", { exact: true });
    await field.focus();
    await field.press("ControlOrMeta+a");
    await field.press("ControlOrMeta+c");
    await field.fill("Discard this");
    await field.press("ControlOrMeta+a");
    await field.press("ControlOrMeta+v");
    assert.equal(await field.inputValue(), "Made by hand");
    await field.fill("Unsent");
    await text("6 / 4096 bytes").waitFor();
    await text("Send").click({ trial: true });
    await text("Discard").click();
    await page.waitForFunction(() => document.querySelector('input[placeholder="Caption"]')?.value === "Made by hand");
    assert.equal(await field.inputValue(), "Made by hand");
    const caption = "Cre\u0301er 東京 👩🏽‍🎨";
    await field.fill(caption);
    assert.equal(await page.evaluate(() => window.events.length), 2);
    await capture("caption");
    await field.press("Enter");
    await text("Review source change").waitFor();
    await capture("caption-review");
    assert.deepEqual((await grants()).at(-1), { caption: "Made by hand" });
    assert.equal(await page.evaluate(() => window.events.at(-1)), caption);
    await applyAndUndo(original.replace("Made by hand", caption));
    await editor("Badge Caption", "CaptionEditor");
    await start("showsCaption");
    await page.getByRole("switch", { name: "Show caption" }).click();
    await text("Review source change").waitFor();
    assert.deepEqual((await grants()).at(-1), { showsCaption: "true" });
    await applyAndUndo(original.replace("showsCaption: true", "showsCaption: false"));
    await editor("Tile Studio", "MosaicEditor");
    const peer = original.replace("Made by hand", "Other tab");
    const sent = await grants();
    await peerSave(3, original, peer); // Site.swift in this sorted ZIP.
    await start("tiles");
    await staleReview.waitFor();
    assert.deepEqual(await grants(), sent, "no stale values sent to a new guest");
    assert.equal(await text("Run Once").count(), 0);
    await page.setViewportSize({ width: 390, height: 844 });
    await capture("stale-fields");
    await text("Reload Project").click();
    await page.getByTestId("close-editor").waitFor({ state: "hidden" });
    await page.setViewportSize({ width: 1280, height: 900 });
    assert.equal(await action("Code").inputValue(), peer);
    await editor("Badge Caption", "CaptionEditor");
    await text('"Other tab"').waitFor();
    await capture("updated-fields");
    await editor("Tile Studio", "MosaicEditor");
    await start("tiles");
    await text("Cycle palette").click();
    await text("Cancel Session").click();
    await start("tiles");
    await text("Cycle palette").click();
    await text("Review source change").waitFor();
    const registration = fs.readFileSync(path.join(fixture, "Editor.swift"), "utf8");
    const tile = registration.indexOf('.editor("Tile Studio"');
    const other = registration.indexOf('.editor("Badge Caption"');
    assert(tile > 0 && tile < other);
    await peerSave(0, registration, registration.slice(0, tile) + registration.slice(other));
    await text("Apply to Swift").click();
    await staleReview.waitFor();
    assert.equal(await action("Code").inputValue(), peer);
    assert.equal((await writes()).length, 8);
    assert.equal(await text("Run Once").count(), 0);
    await capture("stale");
    await text("Reload Project").click();
    await page.getByTestId("close-editor").waitFor({ state: "hidden" });
    await action("Open With").click();
    await text("Badge Caption · Heartbeat").waitFor();
    assert.equal(await text("Tile Studio · Heartbeat").count(), 0);
    await capture("updated-registration");
    assert.deepEqual(errors, []);
    console.log("Source ZIP, keyboard grants, declined fields, tile preview, caption, toggle, undo, cancel and stale reload passed.");
  } catch (error) {
    await capture("failure");
    console.error(errors, (await page.locator("body").innerText()).slice(-1050));
    throw error;
  } finally {
    await browser.close();
    fs.rmSync(root, { recursive: true });
  }
};
check().catch(error => { console.error(error); process.exitCode = 1; });
