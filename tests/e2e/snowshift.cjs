// Run against the splash site with CHROMIUM and playwright-core.
// Linux headless SwiftShader needs both ANGLE and Vulkan to present a canvas.
const { chromium } = require("playwright-core");
const { join, resolve } = require("node:path");
const assert = require("node:assert/strict");

async function check() {
  const root = resolve(process.argv[2]);
  const browser = await chromium.launch({
    executablePath: process.env.CHROMIUM,
    args: ["--enable-unsafe-webgpu", "--use-angle=swiftshader", "--enable-features=Vulkan", "--use-vulkan=swiftshader"],
  });
  try {
    const page = await browser.newPage({ viewport: { width: 390, height: 844 }, hasTouch: true });
    const errors = [];
    page.on("pageerror", error => errors.push(error.message));
    const base = "https://shaker.test/shaker/";
    await page.route("**/*", async route => {
      const url = new URL(route.request().url());
      if (!url.href.startsWith(base)) return route.abort();
      const path = url.pathname.slice("/shaker/".length);
      try {
        await route.fulfill({
          path: join(root, path, path.endsWith("/") ? "index.html" : ""),
          headers: { "Cross-Origin-Embedder-Policy": "require-corp", "Cross-Origin-Opener-Policy": "same-origin" },
        });
      } catch {
        await route.fulfill({ status: 404 });
      }
    });
    // Keep a reference to the actual canvas device. Destruction delivers the
    // browser's real lost promise even when the game has no frames pending.
    await page.addInitScript(() => {
      const configure = GPUCanvasContext.prototype.configure;
      GPUCanvasContext.prototype.configure = function (options) {
        configure.call(this, options);
        window.lastDevice = options.device;
      };
    });
    const item = name => page.getByText(name, { exact: true }).first();
    const tap = name => item(name).tap();
    const game = page.getByTestId("snowshift-game");
    const advanced = async previous => {
      const result = await page.waitForFunction(before => {
        const match = document.body.innerText.match(/(\d+) m left/);
        return match && Number(match[1]) < before && Number(match[1]);
      }, previous);
      return result.jsonValue();
    };
    await page.goto(base + "app/");
    await tap("3D Studio");
    await tap("Scene");
    await tap("Open");
    await tap("Play Snowshift");
    await tap("Drop in   ↗");
    let remaining = await advanced(1620);
    for (let round = 0; round < 2; ++round) {
      await page.evaluate(() => window.lastDevice.destroy());
      await item("Snowshift lost its graphics connection.").waitFor();
      assert.equal(await game.count(), 0);
      await tap("Reload");
      await tap("Resume");
      const before = remaining;
      remaining = await advanced(before);
      console.log("Metres left before loss and after resuming", before, remaining);
    }
    await tap("Pause");
    await tap("Swift");
    await tap("Files (10)");
    await tap("Examples/Snowshift/Moves/Backflip.swift");
    assert.match(await page.getByTestId("swift-source-preview").innerText(), /func Backflip/);
    await tap("Back to Snowshift");
    await tap("Done");
    await item("Scene").waitFor();
    assert.deepEqual(errors, []);
    console.log("Snowshift resumed twice after device loss and returned to Studio.");
  } finally {
    await browser.close();
  }
}
check().catch(error => { console.error(error); process.exitCode = 1; });
