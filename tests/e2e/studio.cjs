// Run against the default splash site.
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
    await item("Paint").click();
    await item("Steel").click();
    await item("+ Rust").click();
    await item("+ Wet").click();
    await item("↓").click();
    const layers = () => page.getByText(/^(rust|wet)$/).allTextContents();
    await page.getByText(/^(rust|wet)$/).first().and(page.getByText("wet", { exact: true })).waitFor();
    assert.deepEqual(await layers(), ["wet", "rust"]);
    await item("↶").click();
    await page.getByText(/^(rust|wet)$/).first().and(page.getByText("rust", { exact: true })).waitFor();
    assert.deepEqual(await layers(), ["rust", "wet"]);
    await item("Object").click();
    await item("Create clip").click();
    await item("Key camera").click();
    await item("1 key").waitFor();
    await returnToProjects();
    await enter();
    await item("1 key").waitFor();
    await item("Swift").click();
    await item("Files (3)").click();
    await item("Sources/ShakerExamples/Countertop.swift").click();
    await item("Edit Draft").click();
    const reference = page.locator("textarea:visible").first();
    const initialSource = await reference.inputValue();
    assert(initialSource.includes("public enum Countertop"));
    assert((await reference.boundingBox()).height > 100, "Draft editor collapsed on desktop");
    const revised = "// Keep this draft across scene undo\n" + initialSource;
    await reference.fill(revised);
    await item("Unsaved").waitFor();
    await item("Save").click();
    await item("Saved The falling vase").waitFor();
    await item("Unsaved").waitFor({state:"detached"});
    await reference.fill(initialSource);
    await item("Unsaved").waitFor();
    await item("The falling vase •").waitFor();
    await item("↶").click();
    await item("0 keys").waitFor();
    assert.equal(await reference.inputValue(), initialSource);
    await item("↷").click();
    await item("1 key").waitFor();
    await item("Unsaved").waitFor();
    assert.equal(await reference.inputValue(), initialSource);
    await reference.fill(revised);
    await item("Unsaved").waitFor({state:"detached"});
    await item("The falling vase •").waitFor({state:"detached"});
    if (process.env.PROOF) await page.screenshot({path:join(process.env.PROOF, "desktop-draft.png")});
    await item("Swift").click();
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
      await page.waitForFunction(expected => document.querySelector("textarea")?.value === expected, initial);
      await item("↷").click();
      await page.waitForFunction(expected => document.querySelector("textarea")?.value === expected, updated);
      await build(updated.replace("Chair(", "NoSuchChair("));
      await page.getByText(/cannot find 'NoSuchChair'/).first().waitFor();
      await item("101 meshes").waitFor();
      await item("Save").click();
      await editor.fill(initial + "\n// cancellation");
      await item("Build scene").click();
      await item("Cancel build").click();
      await item("101 meshes").waitFor();
      await editor.fill(initial);
      await item("Inputs").click();
      await page.waitForFunction(() => document.querySelector("textarea")?.value.includes("@SceneInput"));
      const vessels = await editor.inputValue();
      await build(vessels);
      await item("4 meshes").waitFor();
      await item("Vessels").waitFor();
      // The Vessels control is below the label and above Weight.
      const slider = async fraction => {
        const label = await item("Vessels").boundingBox();
        const next = await item("Weight").boundingBox();
        const right = await item("0.65 kg").boundingBox();
        const width = right.x + right.width - label.x;
        await page.mouse.click(label.x + fraction * width, (label.y + label.height + next.y) / 2 - 4);
      };
      await slider(0.96);
      await item("8 meshes").waitFor();
      await slider(0.5);
      await item("5 meshes").waitFor();
      await item("↶").click();
      await item("8 meshes").waitFor();
      const titled = vessels.replace("Stoneware", "Studio pots");
      await build(titled);
      await item("Built Scene.swift · Studio pots").waitFor();
      await item("8 meshes").waitFor();
      await item("Reset to Swift").click();
      await item("4 meshes").waitFor();
      await item("↶").click();
      await item("8 meshes").waitFor();
      await build(titled.replace("Vase(height:", "Missing(height:"));
      await page.getByText(/cannot find 'Missing'/).first().waitFor();
      await slider(0.5);
      await item("5 meshes").waitFor();
      // These programs compile and run, but collide with a manually added
      // node. Rejected candidates must not evict the last usable module.
      await item("+ Add").click();
      await item("Box").click();
      await item("6 meshes").waitFor();
      for (const name of ["First", "Second"]) {
        await build(titled.replace('Node("floor"', 'Node("model-1", name: "' + name + '")\n        Node("floor"'));
        await page.getByText(/duplicateID.*model-1/).first().waitFor({ timeout: 5000 });
      }
      await slider(0.96);
      await item("9 meshes").waitFor({ timeout: 5000 });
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
