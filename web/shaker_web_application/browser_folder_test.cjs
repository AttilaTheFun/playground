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

// Two independent app snapshots can both reach the first Open Orbit.
async function checkOrbitStarter(page, peer) {
  const claim = (tab, id) => tab.evaluate(async id => {
    const { createFolderPicker } = await import("./folder_picker.js");
    const picker = window.testPicker = createFolderPicker();
    const index = JSON.stringify({ id, paths: ["Package.swift"] });
    return JSON.parse(await picker.orbitStarter(index, JSON.stringify([id]))).id;
  }, id);
  const [a, b] = await Promise.all([claim(page, "folder-a"), claim(peer, "folder-b")]);
  assert.equal(a, b);
  const winner = a === "folder-a" ? page : peer;
  await winner.evaluate(async id => {
    const picker = window.testPicker;
    await picker.createSources("folder-other", '["Other"]');
    await picker.removeSources("folder-other");
    if (JSON.parse(await picker.orbitStarter("", "")).id !== id) throw Error("Lost Orbit starter");
    if (JSON.parse(await picker.readSources(id, "[0]"))[0] !== id) throw Error("Wrong Orbit sources");
    await picker.removeSources(id);
  }, a);
  assert.equal(await peer.evaluate(() => window.testPicker.orbitStarter("", "")), "");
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
    await item("Edit source").waitFor();
    const local = await page.evaluate(() => window.__shakerHost.compile("// default local scope"));
    assert.match(local, /couldn’t load/);
    const peer = dev ? null : await context.newPage();
    if (peer) {
      peer.setDefaultTimeout(8_000);
      peer.on("pageerror", error => errors.push(error.message));
      await peer.goto(page.url());
      await peer.getByText("Edit source", { exact: true }).first().waitFor();
      await checkOrbitStarter(page, peer);
      await page.bringToFront();
    }
    await choose();
    await code.waitFor();
    assert((await code.inputValue()).includes("FakeManifest"));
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
        await item("Counter").click();
        await item("Edit source").waitFor();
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
    assert.match(starter, /#Preview \{ RootView\(\) \}/);
    const edited = starter.replace("Hello, Isomer", "New package");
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
      await other("Living Typography").click();
      await peer.getByText(/struct LivingTypographyApp/).first().waitFor();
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
      await other("Counter").click();
      await other("Edit source").waitFor();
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
      await item("Counter").click();
      await item("Edit source").click();
      const saved = await code.inputValue() + '\n#Preview("Demo") { Text("Local sample") }\n';
      await code.fill(saved);
      await item("Save").click();
      await code.waitFor({ state: "hidden" });
      // A failed preview and its retry both stay local. Only a separate
      // explicit Run of this standalone project can use the dev service.
      fault = "missing";
      await item("Preview").click();
      await item("Retry").click();
      await item("Cancel").click();
      assert.deepEqual(requests, []);
      await item("Run project").click();
      await item("Synthetic standalone diagnostic").waitFor();
      assert.equal(requests.length, 1);
      assert.deepEqual(requests[0].slice(0, 2), ["POST", "compile"]);
      assert.match(requests[0][2], /struct CounterApp/);
      assert.doesNotMatch(requests[0][2], /#Preview|Local sample/);
      await item("Done").click();
      await page.reload();
      await item("Edit source").click();
      await checkCode(saved);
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
    console.log("Folder selection, new packages, multi-tab autosave, registration, removal, retries and standalone-only dev builds passed.");
  } finally {
    await browser.close();
    fs.rmSync(root, { recursive: true, force: true });
  }
}
check().catch(error => { console.error(error); process.exitCode = 1; });
