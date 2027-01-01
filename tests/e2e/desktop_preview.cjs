// Run from the repository root with Playwright Core installed.
// node tests/e2e/desktop_preview.cjs <shaker_toolchain> <shaker_sdk> <web-run site>
const { chromium } = require("playwright-core");
const { execFileSync } = require("node:child_process");
const { mkdtempSync, readdirSync, rmSync } = require("node:fs");
const { tmpdir } = require("node:os");
const { join, resolve } = require("node:path");
const assert = require("node:assert/strict");

async function check(toolchain, sdk, runtime) {
  assert(toolchain && sdk && runtime, "Pass the desktop toolchain, SwiftUI SDK and web-run site");
  const root = mkdtempSync(join(tmpdir(), "shaker-preview-"));
  const driver = join(root, "driver");
  let browser;
  try {
    execFileSync("swiftc", [
      "-j1", "-swift-version", "6", "-module-cache-path", join(root, "modules"),
      "shared/compiler/BundledCompiler.swift", "shared/compiler/CompilerArguments.swift",
      "shared/compiler/SceneProcess.swift", "Sources/ShakerWorkspace/ProjectPreview.swift",
      "tests/ShakerWorkspaceTests/ProjectPreviewFixture.swift", "tests/e2e/preview/main.swift", "-o", driver,
    ], { stdio: "inherit", timeout: 120000 });
    execFileSync(driver, [resolve(toolchain), resolve(sdk), root], {
      stdio: "inherit", timeout: 240000, env: { ...process.env, TMPDIR: root },
    });
    assert.deepEqual(readdirSync(root).filter(name => name.startsWith("shaker-build-")), []);
    browser = await chromium.launch({ executablePath: process.env.CHROMIUM });
    const page = await browser.newPage({ serviceWorkers: "block" });
    const issues = [];
    const origin = "https://preview.test";
    page.on("pageerror", error => issues.push(error.message));
    // Serve the real browser runtime entirely from the selected local SDK.
    await page.route("**/*", route => {
      const url = new URL(route.request().url());
      const match = /^\/(app|preview|standalone|graph)\/(index\.html|app\.wasm|(?:runtime\/)?[\w.-]+\.js)$/.exec(url.pathname);
      if (url.origin !== origin || !match || url.search) {
        issues.push(url.href);
        return route.abort();
      }
      const [, program, file] = match;
      const wasm = file === "app.wasm";
      return route.fulfill({
        path: wasm ? join(root, program, file) : join(runtime, file),
        contentType: wasm ? "application/wasm" : file === "index.html" ? "text/html" : "application/javascript",
      });
    });
    for (const name of ["app", "preview", "standalone", "graph", "app"]) {
      const morning = "Morning in the app", evening = "Evening in the preview";
      const expected = name === "app" ? morning : evening;
      const note = page.getByText("A note from the companion view", { exact: true });
      await page.goto(origin + "/" + name + "/index.html");
      await page.getByText(expected, { exact: true }).waitFor({ timeout: 10000 });
      assert.equal(await page.getByText(name === "app" ? evening : morning, { exact: true }).count(), 0);
      assert.equal(await note.count(), 0);
      await page.getByRole("button", { name: "Open note" }).click({ timeout: 5000 });
      await note.waitFor({ timeout: 5000 });
      assert.deepEqual(issues, []);
      console.log(name, expected, "companion button passed");
    }
  } finally {
    await browser?.close();
    rmSync(root, { recursive: true, force: true });
  }
}

check(...process.argv.slice(2)).catch(error => {
  console.error(error);
  process.exitCode = 1;
});
