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

async function exercise(browser, root, dev) {
  const page = await browser.newPage({ viewport: { width: 1220, height: 800 }, serviceWorkers: "block" });
  const origin = dev ? "http://127.0.0.1:8090" : "https://app.invalid";
  const requests = [], errors = [];
  let fault = "missing";
  page.setDefaultTimeout(8_000);
  page.on("pageerror", error => errors.push(error.message));
  await page.route("**/*", async route => {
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
  const choose = async () => {
    await menu();
    const selecting = page.waitForEvent("filechooser");
    await item("Open…").click();
    await (await selecting).setFiles(root);
  };
  try {
    await page.goto(origin + "/?compiler=dev");
    await item("Edit source").waitFor();
    const local = await page.evaluate(() => window.__shakerHost.compile("// default local scope"));
    assert.match(local, /couldn’t load/);
    await choose();
    await code.waitFor();
    assert((await code.inputValue()).includes("FakeManifest"));
    assert.equal(await item("Run File").count(), 0);
    await item("Sources").click();
    await item("Leaf").click();
    await item("App.swift").click();
    await item("Sources/Leaf/App.swift").waitFor();
    assert.equal(await code.inputValue(), sample);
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
    await item("Tests/App.swift").waitFor();
    assert.equal(await code.inputValue(), "// helper\n");
    await code.fill("// changed helper\n");
    await page.reload();
    await item("Tests/App.swift").waitFor();
    assert.equal(await code.inputValue(), "// changed helper\n");
    await item("Sources").click();
    await item("Leaf").click();
    await item("App.swift").click();
    await item("Sources/Leaf/App.swift").waitFor();
    assert.equal(await code.inputValue(), "// local-edit\n" + sample);
    assert(!/Generated.swift|Readme.txt/.test(await page.locator("body").innerText()));
    assert.equal(fs.readFileSync(path.join(root, "Sources", "Leaf", "App.swift"), "utf8"), sample);
    assert.deepEqual(requests, []);
    await menu();
    await item("New Project…").click();
    await item("Create").click();
    await item("Untitled").waitFor();
    await item("Run project").waitFor();
    if (dev) {
      await item("Run project").click();
      await item("Synthetic standalone diagnostic").waitFor();
      assert.equal(requests.length, 1);
      assert.deepEqual(requests[0].slice(0, 2), ["POST", "compile"]);
      assert.match(requests[0][2], /struct MyApp/);
    }
    assert.deepEqual(errors, []);
  } finally {
    await page.close();
  }
}

async function check() {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "shaker-folder-"));
  const browser = await chromium.launch({ executablePath: process.env.CHROMIUM });
  try {
    for (const [file, text] of [["Package.swift", sample.replace("Sample", "FakeManifest")],
      ["Sources/Leaf/App.swift", sample], ["Tests/App.swift", "// helper\n"],
      [".build/Generated.swift", "// hidden output"], ["Readme.txt", "not Swift"]]) {
      fs.mkdirSync(path.dirname(path.join(root, file)), { recursive: true });
      fs.writeFileSync(path.join(root, file), text);
    }
    await exercise(browser, root, false);
    await exercise(browser, root, true);
    console.log("Folder selection, browser autosave, retries and standalone-only development builds passed.");
  } finally {
    await browser.close();
    fs.rmSync(root, { recursive: true, force: true });
  }
}
check().catch(error => { console.error(error); process.exitCode = 1; });
