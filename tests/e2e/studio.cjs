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
    await page.goto(base + "app/?viewport=cpu");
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
    assert.deepEqual(errors, []);
    console.log("Studio retained the animation and undo history across project switches");
  } finally {
    await browser.close();
  }
}

check().catch(error => { console.error(error); process.exitCode = 1; });
