// Run the actual MapExplorer product in the browser shell. Answer tile
// requests locally so this test never consumes public tile service capacity.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { chromium } = require("playwright-core");

const [site, sdk] = process.argv.slice(2).map(value => path.resolve(value));
const origin = "https://shaker.invalid";
const gpu = process.env.SHAKER_WEBGPU === "1";

async function test() {
  const browser = await chromium.launch({ executablePath: process.env.CHROMIUM, args: [
    "--js-flags=--liftoff-only --no-wasm-tier-up --wasm-num-compilation-tasks=1",
    ...(gpu ? ["--enable-unsafe-webgpu", "--enable-features=Vulkan", "--use-angle=swiftshader"] : []),
  ] });
  const page = await browser.newPage({ viewport: { width: 1024, height: 768 }, serviceWorkers: "block" });
  const errors = [], tiles = [];
  page.on("pageerror", error => errors.push(error.message));
  await page.route("**/*", route => {
    const request = route.request();
    const url = new URL(request.url());
    const file = url.pathname.slice(1) || "index.html";
    if (request.method() === "GET" && url.origin === "https://tile.openstreetmap.org" &&
        /^\d+\/\d+\/\d+\.png$/.test(file)) {
      tiles.push(file);
      return route.fulfill({ contentType: "image/png", headers: { "Access-Control-Allow-Origin": "*" },
        body: Buffer.from("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=", "base64") });
    }
    if (url.origin !== origin || request.method() !== "GET" || file.includes("..")) {
      errors.push("Unexpected request " + file);
      return route.abort();
    }
    const asset = file.startsWith("toolchain/") ? path.join(sdk, file.slice("toolchain/".length)) : path.join(site, file);
    return fs.existsSync(asset) ? route.fulfill({ path: asset }) : route.fulfill({ status: 404, body: "" });
  });
  try {
    await page.goto(origin + (gpu ? "/?projectRenderer=webGPU" : "/"));
    await page.getByLabel("Choose Product", { exact: true }).click();
    await page.getByText("MapExplorer", { exact: true }).click();
    await page.getByLabel("Run Product", { exact: true }).click();
    const run = page.locator(".run-host");
    await run.waitFor({ timeout: 90_000 });
    await page.waitForFunction(() => window.__shakerHost.uiTree().includes("OpenStreetMap"), null, { timeout: 15_000 });
    const log = await page.evaluate(() => window.__shakerHost.logs());
    if (gpu) {
      assert(log.includes("DOM for interactive maps"), log);
      await page.getByLabel("Show Inspector", { exact: true }).click();
      await page.getByText(/Project renderer: DOM for interactive maps/).first().waitFor();
      await page.getByLabel("Hide Inspector", { exact: true }).click();
    }
    const camera = () => page.evaluate(() => window.__shakerHost.uiTree().split("\n")
      .find(line => line.includes(" hostView/map ")));
    const changed = async previous => {
      await page.waitForFunction(last => {
        const current = window.__shakerHost.uiTree().split("\n").find(line => line.includes(" hostView/map "));
        return current && current !== last;
      }, previous, { timeout: 5000 });
      return camera();
    };
    await run.locator('img[src^="https://tile.openstreetmap.org/"]').first().waitFor();
    assert(tiles.length > 0, "No map tiles requested");
    const original = await camera();
    assert.match(original, /37\.7955,-122\.44,11\.5/);
    await run.getByLabel("Zoom in", { exact: true }).click();
    const zoomed = await changed(original);
    assert.match(zoomed, /,12\.5,/);
    await page.mouse.move(500, 280);
    await page.mouse.down();
    await page.mouse.move(730, 320, { steps: 14 });
    await page.mouse.up();
    const panned = await changed(zoomed);
    await run.getByLabel("Tilt / Rotate up", { exact: true }).click();
    await changed(panned);
    const final = await camera();
    assert.match(final, /,10\.0"/);
    await page.getByRole("button", { name: "Stop", exact: true }).click();
    if (gpu) {
      // The fallback must end with this run. A different build still
      // receives the user's WebGPU renderer selection.
      await page.getByLabel("Choose Product", { exact: true }).click();
      await page.getByText("2048", { exact: true }).last().click();
      await page.getByLabel("Run Product", { exact: true }).click();
      await page.waitForFunction(() => window.__shakerHost.logs().includes("Project renderer: WebGPU"), null,
        { timeout: 90_000 });
      await page.getByRole("button", { name: "Stop", exact: true }).click();
    }
    assert.deepEqual(errors, []);
    console.log("MapExplorer rendered", tiles.length, "tile requests", final);
  } catch (error) {
    console.error(errors, tiles.length, await page.evaluate(() => window.__shakerHost?.logs()));
    console.error((await page.evaluate(() => window.__shakerHost?.uiTree()))?.slice(0, 850));
    throw error;
  } finally {
    await browser.close();
  }
}
test().catch(error => { console.error(error); process.exitCode = 1; });
