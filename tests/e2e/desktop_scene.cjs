// Smoke-test the desktop compilation path and its isolated scene worker.
// Requires a packaged toolchain, //studio:scene_sdk and Playwright Core.
const { chromium } = require("playwright-core");
const { execFileSync } = require("node:child_process");
const { mkdtempSync, readFileSync, readdirSync, rmSync } = require("node:fs");
const { tmpdir } = require("node:os");
const { join, resolve } = require("node:path");
const assert = require("node:assert/strict");

async function check(toolchain, sdk) {
  assert(toolchain && sdk, "Pass the shaker_toolchain and scene_sdk directories");
  const root = mkdtempSync(join(tmpdir(), "shaker-scene-"));
  const binary = join(root, "driver");
  const wasm = join(root, "scene.wasm");
  let browser;
  try {
    execFileSync("swiftc", [
      "shared/compiler/BundledCompiler.swift", "shared/compiler/CompilerArguments.swift",
      "shared/compiler/SceneCompiler.swift", "shared/compiler/SceneProcess.swift", "tests/e2e/scene/main.swift", "-o", binary,
    ], { stdio: "inherit", timeout: 120000 });
    execFileSync(binary, [resolve(toolchain), resolve(sdk), wasm], {
      stdio: "inherit", timeout: 120000, env: { ...process.env, TMPDIR: root },
    });
    assert.deepEqual(readdirSync(root).filter(file => /^(scene-|shaker-build-)/.test(file)), []);
    browser = await chromium.launch({ executablePath: process.env.CHROMIUM });
    const page = await browser.newPage();
    // Ensure a broken worker deadline also terminates the test.
    const watchdog = setTimeout(() => browser.close(), 30000);
    watchdog.unref();
    await page.route("**/*", route => route.abort());
    const resource = name => readFileSync("web/shaker_web_application/" + name + ".js", "utf8");
    await page.addScriptTag({ path: "studio/MacScene.js" });
    await page.evaluate(([driver, builder]) => sceneHost.install(driver, builder),
      [resource("toolchain_driver"), resource("scene_builder")]);
    const evaluate = (bytes, values = {}, key = "accepted") =>
      page.evaluate(([key, bytes, values]) => sceneHost.evaluate(key, bytes, JSON.stringify({ values })),
        [key, bytes, values]);
    const original = await evaluate(readFileSync(wasm).toString("base64"));
    assert(!original.startsWith("!"), original.slice(0, 256));
    const height = text => JSON.parse(text).scene.inputs.find(field => field.id === "height").value;
    assert.equal(height(original), 0.56);
    await page.evaluate(() => sceneHost.accept());
    const rejected = await evaluate(readFileSync(wasm).toString("base64"), {}, "rejected");
    assert.equal(height(rejected), 0.56);
    assert.match(await evaluate("", {}, "rejected"), /^!Scene cache unavailable/);
    assert.equal(height(await evaluate("", { height: 0.66 })), 0.66);
    const cancelled = await page.evaluate(() => {
      const result = sceneHost.evaluate("accepted", "", "{}");
      sceneHost.cancel();
      return result;
    });
    assert.equal(cancelled, "!Build cancelled");
    assert.match(await evaluate("AA==", {}, "invalid"), /^!/);
    assert.match(await evaluate("", {}, "invalid"), /^!Scene cache unavailable/);
    const started = performance.now();
    const slow = await evaluate(readFileSync(wasm + ".loop").toString("base64"), {}, "loop");
    assert.match(slow, /^!Scene evaluation exceeded five seconds/);
    assert(performance.now() - started >= 4900);
    assert.match(await evaluate("", {}, "loop"), /^!Scene cache unavailable/);
    assert.deepEqual(JSON.parse(await evaluate("")), JSON.parse(original));
    clearTimeout(watchdog);
    console.log("Desktop scene compiler, worker, five-second loop timeout and recovery passed");
  } finally {
    await browser?.close();
    rmSync(root, { recursive: true, force: true });
  }
}

check(...process.argv.slice(2)).catch(error => {
  console.error(error);
  process.exitCode = 1;
});
