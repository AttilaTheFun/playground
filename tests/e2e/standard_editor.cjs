// Run against the packaged default site, with its local Swift compiler.
// Only the local files under that site are served. No API key is needed.
const { chromium } = require("playwright-core");
const { join, resolve } = require("node:path");
const assert = require("node:assert/strict");

async function check() {
  const root = resolve(process.argv[2]);
  const browser = await chromium.launch({ executablePath: process.env.CHROMIUM });
  const base = "https://shaker.test/shaker/";
  try {
    const page = await browser.newPage({ viewport: { width: 1320, height: 870 } });
    const errors = [];
    page.on("pageerror", error => errors.push(error.message));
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
    const item = name => page.getByText(name, { exact: true }).first();
    // Run on a packaged standard site. Even preview URL options must not
    // activate the Studio bridge, fetch its workers or replace the agent.
    const studioRequests = [];
    page.on("request", request => {
      if (/\/(StudioBridge|RadiusHost|scene_host|scene_builder)\.js/.test(request.url())) {
        studioRequests.push(new URL(request.url()).pathname);
      }
    });
    const label = name => page.getByLabel(name, { exact: true });
    const checkEditor = async () => {
      await item("Counter").waitFor();
      await item("What should we build?").waitFor();
      await page.getByPlaceholder("Describe the app…").waitFor();
      assert.equal(await item("3D Studio").count(), 0);
      assert.equal(await item("Run project").count(), 0);
    };
    await page.goto(base + "app/?scenes=swift&compiler=swift");
    await checkEditor();
    await label("Search projects").fill("pLaNnEr");
    await item("Date Planner").waitFor();
    await item("Living Typography").waitFor({ state: "hidden" });
    await label("Search projects").fill("POKÉ");
    await item("Pokédex").waitFor();
    await item("Date Planner").waitFor({ state: "hidden" });
    await label("Search projects").fill("");
    await item("Living Typography").waitFor();
    if (process.argv.includes("--search-only")) {
      assert.deepEqual(errors, []);
      console.log("Mixed-case and accented project search passed");
      return;
    }
    await label("Settings").click();
    await page.getByPlaceholder(/OpenRouter API key/).waitFor();
    await item("Done").click();
    await label("Edit").click();
    const code = label("Code");
    const original = await code.inputValue();
    assert(original.includes("Hello from Isomer!"));
    const edited = original.replace("Hello from Isomer!", "Saved Counter");
    await code.fill(edited);
    await item("Save").click();
    await code.waitFor({ state: "hidden" });
    await page.reload();
    await checkEditor();
    await label("Run").click();
    await page.waitForFunction(() => window.__shakerHost.uiTree().includes("Saved Counter"), null, { timeout: 120000 });
    await page.evaluate(() => window.__shakerHost.tap("Tap me"));
    await page.waitForFunction(() => window.__shakerHost.uiTree().includes("Tapped 1 times"));
    await page.evaluate(() => window.__shakerHost.stop());
    assert.deepEqual(studioRequests, []);
    assert.deepEqual(errors, []);
    console.log("Standard editor retained chat, settings, search, saved Swift and Counter interaction");
  } finally {
    await browser.close();
  }
}

check().catch(error => { console.error(error); process.exitCode = 1; });
