// Check that writes by a locally compiled SwiftUI guest cannot replace
// the browser editor's source. All requests are intercepted locally.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { chromium } = require("playwright-core");

const [site, sdk] = process.argv.slice(2).map(value => path.resolve(value));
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
      const asset = file.startsWith("toolchain/") ? path.join(sdk, file.slice("toolchain/".length)) : path.join(site, file);
      if (!fs.existsSync(asset)) return route.fulfill({ status: 404, body: "" });
      return route.fulfill({ path: asset });
    });
    await page.goto(origin);
    await page.getByLabel("Choose Product", { exact: true }).waitFor();
    await page.getByLabel("Project Options", { exact: true }).click();
    const choosing = page.waitForEvent("filechooser");
    await page.getByText("Open…", { exact: true }).click();
    await (await choosing).setFiles(root);
    const code = page.getByLabel("Code", { exact: true });
    await page.waitForFunction(value => document.querySelector("textarea")?.value === value, source);
    await page.evaluate(async () => {
      const folder = await new Promise((resolve, reject) => {
        const open = indexedDB.open("shaker-folders");
        open.onerror = () => reject(open.error);
        open.onsuccess = () => {
          const index = open.result.transaction("sources").objectStore("sources").openCursor();
          index.onsuccess = () => {
            const cursor = index.result;
            if (!cursor) return reject(Error("Missing imported file"));
            if (cursor.value !== document.querySelector("textarea").value) return cursor.continue();
            open.result.close();
            resolve(cursor.key[0]);
          };
        };
      });
      history.replaceState(null, "", "?ISO_TEST_FOLDER=" + folder);
    });
    await page.getByText("Run File", { exact: true }).first().click();
    await page.locator(".run-host").getByText("Guest wrote 0.swift", { exact: true }).waitFor({ timeout: 90_000 });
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
