// node browser_folder_test.cjs <built app site> with playwright-core and
// CHROMIUM as in tests/e2e/standard_editor.cjs. All requests are intercepted.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { chromium } = require("playwright-core");

const site = path.resolve(process.argv[2]);
const devWorker = fs.readFileSync(path.resolve(__dirname, "../../tools/shaker/dev_compile_worker.js"), "utf8");
const sample = "import SwiftUI\n@main struct Sample: App { var body: some Scene { WindowGroup { Text(\"Leaf\") } } }\n";

// Two app snapshots share one durable installation. Neither opening
// another project nor a late starter claim may replace these sources.
async function checkExamples(page, peer) {
  const claim = tab => tab.evaluate(async () => {
    const { createFolderPicker } = await import("./folder_picker.js");
    const picker = createFolderPicker();
    const candidate = JSON.stringify({ id: "folder-late", paths: ["Package.swift"] });
    const { id, paths } = JSON.parse(await picker.examples(candidate, '["late"]', false));
    const slot = paths.indexOf("Package.swift");
    return { id, source: JSON.parse(await picker.readSources(id, JSON.stringify([slot])))[0] };
  });
  const [a, b] = await Promise.all([claim(page), claim(peer)]);
  assert.equal(a.id, b.id);
  assert.match(a.source, /name: "Examples"/);
}

// The Swift host measured one file. A second tab adds an unrelated asset.
// The prior source is still identical but its checked write must now fail.
async function checkMeasuredWrite(page, peer) {
  const id = "folder-size-test";
  await page.evaluate(async id => {
    const { createFolderPicker } = await import("./folder_picker.js");
    await createFolderPicker().createSources(id, JSON.stringify(["live"]));
  }, id);
  assert.equal(await peer.evaluate(async id => {
    const { createFolderPicker } = await import("./folder_picker.js");
    return createFolderPicker().publishMember(id, JSON.stringify({
      paths: ["Art.swift", "Resources/Brush.bmp"], values: ["AA=="], expected: { 0: "live" },
    }));
  }, id), true);
  const states = await page.evaluate(async id => {
    const { createFolderPicker } = await import("./folder_picker.js");
    const storage = createFolderPicker();
    const replace = count => storage.replaceChecked(id, 0, JSON.stringify({
      count, expected: { 0: "live" },
    }), "frozen");
    const read = async () => JSON.parse(await storage.readSources(id, "[0,1]"));
    const values = [await replace(1), await read(), await replace(2), await read()];
    await storage.removeSources(id);
    return values;
  }, id);
  assert.deepEqual(states, [false, ["live", "AA=="], true, ["frozen", "AA=="]]);
}

// The picker must compare all source and resource bytes, even when the
// browser needs the older Base64 decoder. A decoded prefix is insufficient.
async function checkReviewedTool(page) {
  const result = await page.evaluate(async () => {
    const { createFolderPicker } = await import("./folder_picker.js");
    const storage = createFolderPicker(), id = "folder-reviewed-tool";
    const module = new Uint8Array([0, 97, 115, 109, 1, 0, 0, 0]);
    const encoded = "AGFzbQEAAAA=";
    const verify = (text = "Café", asset = "AP8=") =>
      storage.verifyTool(id, 2, JSON.stringify({0: text, 1: asset}), module);
    await storage.createSources(id, JSON.stringify(["Café", "AP8=", encoded]));
    const checks = [];
    try {
      for (const fallback of [false, true]) {
        if (fallback) Object.defineProperty(module, "toBase64", { value: undefined });
        checks.push(await verify(), await verify("Cafe\u0301"), await verify("Café", "AAI="));
        for (const changed of ["AGFzbQEAAAE=", "AGFzbQEAAAB=", "AGFzbQEAAA*=", "AGFzbQEAAAA"]) {
          if (!await storage.replaceSource(id, 2, encoded, changed)) throw Error("Module missing");
          checks.push(await verify());
          if (!await storage.replaceSource(id, 2, changed, encoded)) throw Error("Module changed");
        }
        checks.push(await verify());
      }
    } finally { await storage.removeSources(id); }
    return checks;
  });
  const expected = [true, false, false, false, false, false, false, true];
  assert.deepEqual(result, [...expected, ...expected]);
}

async function exercise(browser, root, dev) {
  const desktop = { width: 1220, height: 800 };
  const context = await browser.newContext({ viewport: desktop, hasTouch: true, serviceWorkers: "block" });
  const page = await context.newPage();
  const origin = dev ? "http://127.0.0.1:8090" : "https://app.invalid";
  const requests = [], errors = [];
  let fault = "missing";
  page.setDefaultTimeout(8_000);
  page.on("pageerror", error => errors.push(error.message));
  await context.route("**/*", async route => {
    const request = route.request();
    const url = new URL(request.url());
    const file = decodeURIComponent(url.pathname).slice(1) || "index.html";
    if (request.method() !== "GET" || request.postData() != null || file === "compile") {
      requests.push([request.method(), file, request.postData()]);
      return route.fulfill({ status: 422, body: "Synthetic standalone diagnostic" });
    }
    if (url.origin !== origin || file.includes("..")) return route.abort();
    if (file === "compiler_worker.js" && dev) {
      const code = fs.readFileSync(path.join(site, file), "utf8");
      return route.fulfill({ contentType: "text/javascript", body: code + "\n" + devWorker });
    }
    if (file === "toolchain/manifest.json") {
      if (fault === "broken") return route.fulfill({ contentType: "application/json", body: "bad JSON" });
      if (fault === "runtime") return route.fulfill({ json: { version: "fixture", files: [], frontend: "empty.wasm" } });
      return route.fulfill({ status: 404, body: "" });
    }
    if (file === "toolchain/empty.wasm") {
      return route.fulfill({ contentType: "application/wasm", body: Buffer.from([0, 97, 115, 109, 1, 0, 0, 0]) });
    }
    if (file === "toolchain_driver.js") {
      // Exercise an actual worker failure after the test module has loaded.
      return route.fulfill({ contentType: "text/javascript", body:
        "export async function compileWithToolchain(t, s) { await t.modules.frontend(); throw new RangeError(s); }" });
    }
    const asset = path.join(site, file);
    if (!fs.existsSync(asset)) return route.fulfill({ status: 404, body: "" });
    return route.fulfill({ path: asset });
  });
  const item = name => page.getByText(name, { exact: true }).first();
  const menu = () => page.getByLabel("Project Options", { exact: true }).click();
  const code = page.getByLabel("Code", { exact: true });
  const checkCode = async value => {
    await page.waitForFunction(text => document.querySelector('textarea[aria-label="Code"]')?.value === text, value);
    assert.equal(await code.inputValue(), value);
  };
  const choose = async (folder = root) => {
    await menu();
    const selecting = page.waitForEvent("filechooser");
    await item("Open…").click();
    await (await selecting).setFiles(folder);
  };
  try {
    await page.goto(origin + "/?compiler=dev");
    await item("Examples").waitFor();
    await page.getByLabel("Choose Product", { exact: true }).waitFor();
    await item("Examples").click();
    const local = await page.evaluate(() => window.__shakerHost.compile("// default local scope"));
    assert.match(local, /couldn’t load/);
    const peer = dev ? null : await context.newPage();
    if (peer) {
      peer.setDefaultTimeout(8_000);
      peer.on("pageerror", error => errors.push(error.message));
      await peer.goto(page.url());
      await peer.getByText("Examples", { exact: true }).first().waitFor();
      await checkExamples(page, peer);
      await checkMeasuredWrite(page, peer);
      await checkReviewedTool(page);
      await page.bringToFront();
    }
    await choose();
    await page.waitForFunction(() => document.querySelector("textarea")?.value.includes("FakeManifest"));
    assert.equal(await item("Run File").count(), 0);
    await item("Empty.swift").click();
    await checkCode("");
    await item("Sources").click();
    await item("Leaf").click();
    await item("App.swift").click();
    await checkCode(sample);
    await code.fill("// local-edit\n" + sample);
    await item("Run File").click();
    await item("Retry").waitFor();
    fault = "broken";
    await item("Retry").click();
    await item("Retry").waitFor();
    fault = "runtime";
    await item("Retry").click();
    await page.getByText(/The Swift compiler stopped/).waitFor();
    assert(!(await page.getByText(/The Swift compiler stopped/).innerText()).includes("local-edit"));
    await item("Done").click();
    await item("Tests").click();
    await page.getByText("App.swift", { exact: true }).last().click();
    await checkCode("// helper\n");
    await code.fill("// changed helper\n");
    await page.reload();
    await checkCode("// changed helper\n");
    await item("Sources").click();
    await item("Leaf").click();
    await item("App.swift").click();
    await checkCode("// local-edit\n" + sample);
    assert(!/Generated.swift|Readme.txt/.test(await page.locator("body").innerText()));
    assert.equal(fs.readFileSync(path.join(root, "Sources", "Leaf", "App.swift"), "utf8"), sample);
    if (!dev) {
      // Both tabs start with the same revision. Let the winner finish and
      // close before the stale tab attempts a write (no live peer to ask).
      await page.reload();
      await code.waitFor();
      const other = await context.newPage();
      other.on("pageerror", error => errors.push(error.message));
      await other.goto(page.url());
      const second = other.getByLabel("Code", { exact: true });
      const newer = "// updated elsewhere\n" + sample;
      const draft = "// my draft\n" + sample;
      assert.equal(await second.inputValue(), "// local-edit\n" + sample);
      await second.fill(newer);
      await other.getByText("Package.swift", { exact: true }).first().click();
      await other.waitForFunction(() => document.querySelector('textarea[aria-label="Code"]')?.value.includes("FakeManifest"));
      await other.close();
      await page.bringToFront();
      await code.fill(draft);
      await item("Save a Copy").waitFor();
      // Leaving the project keeps the draft in memory. Return through
      // both its original row and a different row in the same folder.
      for (const file of ["Sources/Leaf/App.swift", "Package.swift"]) {
        await menu();
        await item("Open Examples").click();
        await page.getByLabel("Choose Product", { exact: true }).waitFor();
        await item("Examples").click();
        await page.getByTestId("swift-file-" + file).click();
        await checkCode(draft);
        await item("Save a Copy").waitFor();
        await item("Reload").waitFor();
      }
      await page.setViewportSize({ width: 390, height: 844 });
      const files = page.getByLabel("Show Project Files", { exact: true });
      await files.tap();
      await item("Project Files").waitFor();
      await page.getByTestId("swift-file-Sources/Leaf/App.swift").waitFor();
      await item("Cancel").tap();
      await checkCode(draft);
      await files.tap();
      await page.getByTestId("swift-file-Package.swift").tap();
      await item("Project Files").waitFor({ state: "hidden" });
      await checkCode(draft);
      await item("Save a Copy").waitFor();
      const copy = await item("Save a Copy").boundingBox();
      const reload = await item("Reload").boundingBox();
      assert(copy.x + copy.width < reload.x && reload.x + reload.width <= 390);
      await page.setViewportSize(desktop);
      await item("Package.swift").click();
      assert.equal(await code.inputValue(), draft);
      const saving = page.waitForEvent("download");
      await item("Save a Copy").click();
      const download = await saving;
      assert.equal(download.suggestedFilename(), "App.swift");
      assert.equal(fs.readFileSync(await download.path(), "utf8"), draft);
      await item("Reload").click();
      await item("Cancel").click();
      assert.equal(await code.inputValue(), draft);
      await item("Reload").click();
      await item("Reload Saved File").click();
      await checkCode(newer);
      await code.fill("// after reload\n" + sample);
      await item("Package.swift").click();
      await page.waitForFunction(() => document.querySelector('textarea[aria-label="Code"]')?.value.includes("FakeManifest"));
      if (!await item("Leaf").count()) {
        await item("Sources").click();
        await item("Leaf").click();
      }
      await item("App.swift").click();
      await item("Run File").waitFor();
      assert.equal(await code.inputValue(), "// after reload\n" + sample);
    }
    assert.deepEqual(requests, []);
    await menu();
    await item("New Project…").click();
    await item("Create").click();
    await item("Untitled").waitFor();
    await page.getByTestId("swift-file-Sources/MyApp/App.swift").waitFor();
    const run = page.getByLabel("Run Product", { exact: true });
    await run.waitFor();
    const starter = await code.inputValue();
    assert.match(starter, /struct MyApp/);
    assert.match(starter, /#Preview\s*\{\s*ContentView\(\)\s*\}/);
    const edited = starter.replace("Hello, world!", "New package");
    await code.fill(edited);
    await run.click();
    await page.getByText(/The Swift compiler stopped/).waitFor();
    await item("Done").click();
    await page.reload();
    await checkCode(edited);
    await run.waitFor();
    assert.deepEqual(requests, []);
    if (peer) {
      // This tab predates BOTH new projects. Neither its navigation nor
      // registering a third project may replace the newer list.
      const other = name => peer.getByText(name, { exact: true }).first();
      const title = path.basename(root);
      await peer.bringToFront();
      await other("Examples").waitFor();
      await peer.getByLabel("Project Options", { exact: true }).click();
      await other("New Project…").click();
      await peer.getByPlaceholder("Untitled").fill("Peer project");
      await other("Create").click();
      await other("Peer project").waitFor();
      await peer.reload();
      await other(title).waitFor();
      await other("Untitled").waitFor();
      await page.bringToFront();
      await page.reload();
      await item("Peer project").waitFor();
      await item(title).click({ button: "right" });
      await item("Delete Browser Copy").click();
      await item("Delete").click();
      await item(title).waitFor({ state: "hidden" });
      // A stale tab still knows this project. Choosing another one and
      // closing the tab must never make the deleted folder reappear.
      await peer.bringToFront();
      await peer.getByLabel("Project Options", { exact: true }).click();
      await other("Open Examples").click();
      await peer.getByLabel("Choose Product", { exact: true }).waitFor();
      await peer.close();
      await page.reload();
      await item("Peer project").waitFor();
      await item("Untitled").waitFor();
      assert.equal(await item(title).count(), 0);
      assert.equal(fs.readFileSync(path.join(root, "Sources", "Leaf", "App.swift"), "utf8"), sample);

      // A nested row deep below the fold needs to be scrolled into view,
      // even if the tree was collapsed before the Reveal action.
      const tree = fs.mkdtempSync(path.join(os.tmpdir(), "shaker-tree-"));
      const target = "Library/Models/ZzzTarget [1].swift";
      const revealed = () => page.waitForFunction(id => {
        const node = Array.from(document.querySelectorAll("[data-testid]"))
          .find(el => el.dataset.testid === id && el.getClientRects().length);
        if (!node) return false;
        const rect = node.getBoundingClientRect();
        return rect.top >= 0 && rect.bottom <= innerHeight + 1;
      }, "swift-file-" + target);
      try {
        fs.mkdirSync(path.dirname(path.join(tree, target)), { recursive: true });
        fs.writeFileSync(path.join(tree, "Package.swift"), "// manifest");
        for (let i = 0; i < 120; i++) fs.writeFileSync(path.join(tree, "Library/Models/Row" + i + ".swift"), "");
        fs.writeFileSync(path.join(tree, target), "// last row");
        await choose(tree);
        await checkCode("// manifest");
        await page.getByLabel("Open Quickly", { exact: true }).click();
        await page.getByPlaceholder("Find a file").fill("ZzzTarget");
        await item(target).click();
        await checkCode("// last row");
        await item("Library").click();
        await page.getByTestId("swift-file-" + target).waitFor({ state: "hidden" });
        await page.getByLabel("Reveal in Sidebar", { exact: true }).click();
        await revealed();
        await page.setViewportSize({ width: 390, height: 844 });
        await page.getByLabel("Show Project Files", { exact: true }).tap();
        await item("Project Files").waitFor();
        await revealed();
        await item("Cancel").tap();
        await checkCode("// last row");
      } finally { fs.rmSync(tree, { recursive: true, force: true }); }
    }
    if (dev) {
      // Folder and package builds, including previews, stay local even
      // when the standalone development compile server is enabled.
      fault = "missing";
      await item("Preview").click();
      await item("Retry").click();
      await item("Cancel").click();
      assert.deepEqual(requests, []);
    }
    if (!dev) {
      await page.setViewportSize(desktop);
      await menu();
      await item("Open Examples").click();
      await page.getByLabel("Choose Product", { exact: true }).waitFor();
      await page.getByLabel("Open Quickly", { exact: true }).click();
      await page.getByPlaceholder("Find a file").fill("Game2048.swift");
      await item("Sources/Game2048/Game2048.swift").click();
      await page.waitForFunction(() => document.querySelector("textarea")?.value.includes("struct Game2048Screen"));
      const edit = "// An independent copy\n" + await code.inputValue();
      await code.fill(edit);
      const download = page.waitForEvent("download");
      await page.getByLabel("Download Swift ZIP", { exact: true }).click();
      const archive = await download;
      assert.match(archive.suggestedFilename(), /\.zip$/);
      assert(fs.readFileSync(await archive.path()).includes(Buffer.from(edit)));
      await menu();
      await item("Open Swift ZIP…").click({ trial: true });
      const selecting = page.waitForEvent("filechooser");
      await item("Open Swift ZIP…").click();
      // Give one stored file a non-source extension. Renaming only the ZIP
      // headers keeps the payload, checksum and all offsets intact.
      const withResource = fs.readFileSync(await archive.path());
      const oldName = "README.md", newName = "README.xx";
      let headers = 0;
      for (let offset = withResource.indexOf(oldName); offset >= 0;
           offset = withResource.indexOf(oldName, offset + oldName.length)) {
        if ((offset >= 30 && withResource.readUInt32LE(offset - 30) === 0x04034b50) ||
            (offset >= 46 && withResource.readUInt32LE(offset - 46) === 0x02014b50)) {
          withResource.write(newName, offset);
          headers++;
        }
      }
      assert.equal(headers, 2);
      await (await selecting).setFiles({ name: "Archive.zip", mimeType: "application/zip", buffer: withResource });
      await item("Examples (2)").waitFor();
      await page.getByLabel("Open Quickly", { exact: true }).click();
      await page.getByPlaceholder("Find a file").fill(newName);
      await page.getByPlaceholder("Find a file").press("Enter");
      await item("Read-only resource").waitFor();
      assert.equal(await code.count(), 0);
      const secondDownload = page.waitForEvent("download");
      await page.getByLabel("Download Swift ZIP", { exact: true }).click();
      assert(fs.readFileSync(await (await secondDownload).path()).equals(withResource));
      await page.getByLabel("Open Quickly", { exact: true }).click();
      await page.getByPlaceholder("Find a file").fill("Game2048.swift");
      await item("Sources/Game2048/Game2048.swift").click();
      await checkCode(edit);
      await item("Examples").click({ button: "right" });
      await item("Delete Browser Copy").click();
      await item("Delete").click();
      await item("Examples").waitFor({ state: "hidden" });
      await page.reload();
      await checkCode(edit);
      assert.equal(await item("Examples").count(), 0);
      await menu();
      await item("Open Examples").click();
      await item("Examples").waitFor();
      await page.waitForFunction(() => document.querySelector("textarea")?.value.includes("import PackageDescription"));
      await item("Examples (2)").waitFor();
      assert.deepEqual(requests, []);
    }
    assert.deepEqual(errors, []);
  } finally {
    await context.close();
  }
}

async function check() {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "shaker-folder-"));
  const browser = await chromium.launch({ executablePath: process.env.CHROMIUM });
  try {
    for (const [file, text] of [["Package.swift", sample.replace("Sample", "FakeManifest")],
      ["Empty.swift", ""], ["Sources/Leaf/App.swift", sample], ["Tests/App.swift", "// helper\n"],
      [".build/Generated.swift", "// hidden output"], ["Readme.txt", "not Swift"]]) {
      fs.mkdirSync(path.dirname(path.join(root, file)), { recursive: true });
      fs.writeFileSync(path.join(root, file), text);
    }
    await exercise(browser, root, false);
    await exercise(browser, root, true);
    console.log("Folder selection, new packages, multi-tab autosave, registration, ZIP round-trip, removal, restore and retries passed.");
  } finally {
    await browser.close();
    fs.rmSync(root, { recursive: true, force: true });
  }
}
check().catch(error => { console.error(error); process.exitCode = 1; });
