// Run against the combined splash site built with --define=shaker_studio=1.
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
    const enter = async () => {
      await item("3D Studio").waitFor();
      assert(!(await page.locator("body").innerText()).includes("\uFFFD"), "Missing sidebar symbol");
      await item("3D Studio").click();
      await item("65 meshes").waitFor();
    };
    const returnToProjects = async () => {
      await item("‹ Projects").click();
      await item("Counter").waitFor();
    };
    const scenes = process.argv.includes("--scenes");
    await page.goto(base + "app/?viewport=cpu" + (scenes ? "&scenes=swift" : ""));
    await item("Counter").waitFor();
    await enter();
    await item("Create clip").click();
    await item("Key camera").click();
    await item("1 key").waitFor();
    await returnToProjects();
    await enter();
    await item("1 key").waitFor();
    await item("↶").click();
    await item("0 keys").waitFor();
    await returnToProjects();
    if (scenes) {
      // This mode needs the packaged toolchain and stage_scene_sdk.py.
      await page.reload();
      await item("Counter").waitFor();
      await enter();
      await item("Open").click();
      await item("Swift scene").click();
      await item("106 meshes").waitFor();
      const editor = page.locator("textarea").first();
      const initial = await editor.inputValue();
      const updated = initial.replace("FloorLamp()", "CoffeeTable().scaled(0.72)");
      const build = async text => {
        await editor.fill(text);
        await item("Build scene").click();
        await item("Build scene").waitFor({ timeout: 120000 });
      };
      await build(updated);
      await item("101 meshes").waitFor();
      await item("↶").click();
      await item("106 meshes").waitFor();
      assert.equal(await editor.inputValue(), initial);
      await item("↷").click();
      await build(updated.replace("Chair(", "NoSuchChair("));
      await page.getByText(/cannot find 'NoSuchChair'/).first().waitFor();
      await item("101 meshes").waitFor();
      await item("Save").click();
      await editor.fill(initial);
      await item("Build scene").click();
      await item("Cancel build").click();
      await item("101 meshes").waitFor();
      await returnToProjects();
      console.log("Swift built a Furniture scene, retained the last good pose and cancelled an edit");
    }
    assert.deepEqual(errors, []);
    console.log("Studio retained the animation and undo history across project switches");
  } finally {
    await browser.close();
  }
}

check().catch(error => { console.error(error); process.exitCode = 1; });
