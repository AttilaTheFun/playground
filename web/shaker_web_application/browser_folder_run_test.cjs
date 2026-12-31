// Optional end-to-end isolation test with the host SDK. Only this trusted
// fixture is compiled by the host. The browser runs the matching prebuilt
// app through its normal worker with all requests intercepted locally.
const assert = require("node:assert/strict");
const { createHash } = require("node:crypto");
const { execFileSync } = require("node:child_process");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { chromium } = require("playwright-core");

const [site, sdk, outputBase] = process.argv.slice(2).map(value => path.resolve(value));
const source = `import SwiftUI
import Isomer
import Foundation

@main struct Writer: App {
    var body: some Scene { WindowGroup { Text(writeFile()) } }

    func writeFile() -> String {
        guard let id = ProcessInfo.processInfo.environment["ISO_TEST_FOLDER"] else { return "Missing id" }
        let manager = FileManager.default
        let root = manager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("shaker").appendingPathComponent(id)
        let file = root.appendingPathComponent("0.swift")
        do {
            try manager.createDirectory(at: root, withIntermediateDirectories: true)
            try Data("Guest wrote 0.swift".utf8).write(to: file)
            return try String(contentsOf: file, encoding: .utf8)
        } catch { return "Write failed" }
    }
}
`;
const wasm = execFileSync("python3", ["-B", "-c", `
import sys
from dev_compile_server import find_toolchain, compile_source
data, error = compile_source(sys.stdin.read(), find_toolchain(sys.argv[1]), sys.argv[2])
if error:
    sys.exit(error)
sys.stdout.buffer.write(data)
`, outputBase, sdk], { cwd: path.resolve(__dirname, "../../tools/shaker"), input: source, maxBuffer: 128 << 20 });

const digest = value => createHash("sha256").update(value).digest("hex");
const version = "folder-test";
const template = { asset: "App.swift", sha256: digest(source), file: "app.wasm", bytes: wasm.length, wasmSha256: digest(wasm) };

async function test() {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "shaker-run-"));
  fs.writeFileSync(path.join(root, "App.swift"), source);
  const browser = await chromium.launch({ executablePath: process.env.CHROMIUM });
  try {
    const page = await browser.newPage({ serviceWorkers: "block" });
    page.setDefaultTimeout(12_000);
    const origin = "https://isolated.invalid";
    const unexpected = [];
    await page.route("**/*", route => {
      const request = route.request();
      const url = new URL(request.url());
      const file = url.pathname.slice(1) || "index.html";
      if (request.method() !== "GET" || url.origin !== origin || file.includes("..")) {
        unexpected.push(file);
        return route.abort();
      }
      if (file === "toolchain/manifest.json") return route.fulfill({ json: { version } });
      if (file === "prebuilt/folder-test/index.json") return route.fulfill({ json: { version, templates: [template] } });
      if (file === "prebuilt/folder-test/app.wasm") return route.fulfill({ contentType: "application/wasm", body: wasm });
      const asset = path.join(site, file);
      if (!fs.existsSync(asset)) return route.fulfill({ status: 404, body: "" });
      return route.fulfill({ path: asset });
    });
    await page.goto(origin);
    await page.getByLabel("Project Options", { exact: true }).click();
    const choosing = page.waitForEvent("filechooser");
    await page.getByText("Open…", { exact: true }).click();
    await (await choosing).setFiles(root);
    const code = page.getByLabel("Code", { exact: true });
    assert.equal(await code.inputValue(), source);
    await page.evaluate(async () => {
      const folder = await new Promise((resolve, reject) => {
        const open = indexedDB.open("shaker-folders");
        open.onerror = () => reject(open.error);
        open.onsuccess = () => {
          const keys = open.result.transaction("sources").objectStore("sources").getAllKeys();
          keys.onsuccess = () => { open.result.close(); resolve(keys.result[0][0]); };
        };
      });
      history.replaceState(null, "", "?ISO_TEST_FOLDER=" + folder);
    });
    await page.getByText("Run File", { exact: true }).first().click();
    await page.locator(".run-host").getByText("Guest wrote 0.swift", { exact: true }).waitFor();
    await page.keyboard.press("Escape");
    await page.reload();
    assert.equal(await code.inputValue(), source);
    assert.equal(fs.readFileSync(path.join(root, "App.swift"), "utf8"), source);
    assert.deepEqual(unexpected, []);
    console.log("The running app wrote 0.swift in its own home. Editor and original bytes stayed intact.");
  } finally {
    await browser.close();
    fs.rmSync(root, { recursive: true, force: true });
  }
}
test().catch(error => { console.error(error); process.exitCode = 1; });
