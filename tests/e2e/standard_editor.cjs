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
    // The default editor shows saved Swift and loads the Studio bridge.
    // The explicit opt-out must ignore even a preview URL.
    const disabled = process.argv.includes("--without-studio");
    const studioRequests = [];
    page.on("request", request => {
      if (/\/(StudioBridge|RadiusHost|scene_host|scene_builder)\.js/.test(request.url())) {
        studioRequests.push(new URL(request.url()).pathname);
      }
    });
    const label = name => page.getByLabel(name, { exact: true });
    const checkEditor = async () => {
      await item("Counter").waitFor();
      await item("App.swift").waitFor();
      await item("Edit source").waitFor();
      assert.equal(await page.getByPlaceholder("Describe the app…").count(), 0);
      assert.equal(await item("3D Studio").count(), disabled ? 0 : 1);
      assert.equal(await item("Run project").count(), 1);
    };
    await page.goto(base + "app/" + (disabled ? "?scenes=swift&compiler=swift" : ""));
    await checkEditor();
    if (process.argv.includes("--project-runs")) {
      await require("./project_runs.cjs")(page, item, label);
      assert.deepEqual(errors, []);
      console.log("Project Run kept code, files, preferences and keychain together after switching and reloading");
      return;
    }
    await page.evaluate(require("./project_search.js"), !disabled);
    if (disabled) assert.deepEqual(studioRequests, []);
    else {
      assert(studioRequests.some(path => path.endsWith("/StudioBridge.js")));
      assert(!studioRequests.some(path => path.includes("scene_")));
    }
    if (process.argv.includes("--search-only")) {
      assert.deepEqual(errors, []);
      console.log("Mixed-case and accented project search passed");
      return;
    }
    await label("Settings").click();
    await item("Version").waitFor();
    assert.doesNotMatch(await page.locator("body").innerText(), /openrouter|use this model/i);
    assert.equal(await page.getByPlaceholder(/API key|Model id/i).count(), 0);
    await item("MCP Setup").click();
    await item("Desktop editing").waitFor();
    assert.equal(await item("Allow Editing").count(), 0);
    await item("Rendering").click();
    await item("Project renderer").waitFor();
    await item("General").click();
    await item("Version").waitFor();
    await item("Done").click();
    await item("Edit source").click();
    const code = label("Code");
    const original = await code.inputValue();
    assert(original.includes("Hello from Isomer!"));
    const edited = original.replace("Hello from Isomer!", "Saved Counter");
    await code.fill(edited);
    await item("Save").click();
    await code.waitFor({ state: "hidden" });
    await page.getByText(/Saved Counter/).waitFor();
    await page.reload();
    await checkEditor();
    await label("Run").click();
    await page.waitForFunction(() => window.__shakerHost.uiTree().includes("Saved Counter"), null, { timeout: 120000 });
    await page.evaluate(() => window.__shakerHost.tap("Tap me"));
    await page.waitForFunction(() => window.__shakerHost.uiTree().includes("Tapped 1 times"));
    await page.evaluate(() => window.__shakerHost.stop());
    if (disabled) assert.deepEqual(studioRequests, []);
    await page.setViewportSize({ width: 390, height: 844 });
    await page.reload();
    await label("Settings").click();
    await item("MCP Setup").waitFor();
    assert.equal(await item("Version").count(), 0);
    for (const [pane, content] of [["MCP Setup", "Desktop editing"], ["Rendering", "Project renderer"],
                                   ["General", "Version"]]) {
      await item(pane).click();
      await item(content).waitFor();
      await page.getByRole("button", { name: "Back", exact: true }).click();
      await item("Done").waitFor();
    }
    await item("Done").click();
    await item("Counter").waitFor();
    assert.deepEqual(errors, []);
    console.log("Source, provider-free settings, search, saved Swift and Counter interaction passed");
  } finally {
    await browser.close();
  }
}

check().catch(error => { console.error(error); process.exitCode = 1; });
