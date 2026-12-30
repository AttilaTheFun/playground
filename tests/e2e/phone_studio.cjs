// Run against the combined site built in opt mode. Exercise both phone
// orientations and the independent, editor-free viewer with local assets.
const assert = require("node:assert/strict");
const { execFileSync } = require("node:child_process");
const { readFileSync } = require("node:fs");
const { chromium } = require("playwright-core");
const { join, resolve } = require("node:path");

async function main() {
  const root = resolve(process.argv[2]);
  const browser = await chromium.launch({ executablePath: process.env.CHROMIUM });
  const base = "https://shaker.test/shaker/";
  const errors = [];
  try {
    const page = await browser.newPage({viewport: {width: 390, height: 844}, hasTouch: true});
    page.on("pageerror", e => errors.push(e.message));
    await page.route("**/*", async route => {
      const url = new URL(route.request().url());
      if (!url.href.startsWith(base)) return route.abort();
      const path = url.pathname.slice("/shaker/".length);
      try {
        await route.fulfill({path: join(root, path, path.endsWith("/") ? "index.html" : ""),
          headers: {"Cross-Origin-Embedder-Policy":"require-corp","Cross-Origin-Opener-Policy":"same-origin"}});
      } catch { await route.fulfill({status:404}); }
    });
    const item = name => page.getByText(name, {exact:true}).first();
    const tap = async name => {
      const el = item(name);
      await el.waitFor();
      const bounds = await el.boundingBox();
      assert(bounds && bounds.x >= -1 && bounds.x + bounds.width <= page.viewportSize().width + 1, name);
      await el.tap();
    };
    await page.goto(base + "view/?scene=watch&frame=portrait&viewport=cpu");
    await item("Play").waitFor();
    assert.equal(await page.evaluate(() => getComputedStyle(document.body).touchAction), "none");
    assert.equal(await page.evaluate(() => getComputedStyle(document.body).userSelect), "none");
    for (const label of ["3D Studio", "Projects", "Inspector", "Export"]) assert.equal(await item(label).count(),0);
    await page.touchscreen.tap(190, 410);
    await item("Pause").waitFor();
    await tap("Pause");
    await tap("Light");
    await item("Reset").waitFor();
    await page.goto(base + "app/?viewport=cpu");
    await tap("3D Studio");
    await tap("Inspector");
    await item("Paint").waitFor();
    await tap("Scene");
    await tap("Open");
    await tap("Living room");
    await tap("Scene");
    await tap("Swift");
    await tap("Files (6)");
    await tap("Sources/ShakerExamples/LivingRoom.swift");
    const preview = page.getByTestId("swift-source-preview");
    await preview.waitFor();
    const caption = await item("Source preview").boundingBox();
    const bounds = await preview.boundingBox();
    assert(caption && bounds && caption.y + caption.height <= bounds.y, "Caption overlaps the code");
    // innerText also includes text clipped to the left of the scroll view.
    // Check every highlighted run, including lines below the fold.
    assert(await preview.evaluate(view => {
      const box = view.getBoundingClientRect();
      const range = document.createRange();
      const nodes = document.createTreeWalker(view, NodeFilter.SHOW_TEXT);
      let count = 0;
      while (nodes.nextNode()) {
        const node = nodes.currentNode;
        if (!node.textContent.trim()) continue;
        range.selectNodeContents(node);
        for (const rect of range.getClientRects()) {
          if (rect.left < box.left - 1 || rect.right > box.right + 1) return false;
          count++;
        }
      }
      return count > 0 && view.textContent.startsWith("import Foundation");
    }), "Part of the Swift listing is outside the phone viewport");
    await tap("Edit Draft");
    const editor = page.locator("textarea:visible").first();
    const original = await editor.inputValue();
    assert(original.startsWith("import Foundation"));
    assert((await editor.boundingBox()).height > 480, "Draft editor collapsed on the phone");
    const changed = original + "\n// alternate living room";
    await editor.fill(changed);
    await item("Unsaved").waitFor();
    if (process.env.PROOF) await page.screenshot({path:join(process.env.PROOF, "phone-draft.png")});
    await tap("Files (6)");
    await tap("Sources/Furniture/Chair.swift");
    assert(!(await preview.innerText()).includes("alternate living room"));
    await tap("Files (6)");
    await tap("Sources/ShakerExamples/LivingRoom.swift");
    // A host can preserve the editing mode for each file.
    if (await editor.isVisible()) {
      assert.equal(await editor.inputValue(), changed);
      await tap("Preview");
    }
    await item("Draft preview").waitFor();
    assert((await preview.innerText()).includes("alternate living room"));
    await tap("Show Source");
    assert(!(await preview.innerText()).includes("alternate living room"));
    await tap("Show Draft");
    await tap("Edit Draft");
    assert.equal(await editor.inputValue(), changed);
    await editor.fill(original);
    await item("Unsaved").waitFor({state:"detached"});
    await tap("Preview");
    await item("Source preview").waitFor();
    await tap("Edit Draft");
    await editor.fill(changed);
    await item("Unsaved").waitFor();
    await tap("Done");
    await tap("Scene");
    await tap("Save");
    await item("Saved Sunday afternoon").waitFor();
    await tap("Scene");
    await tap("Open");
    await tap("Watch");
    await tap("Scene");
    await tap("Open");
    await tap("Sunday afternoon");
    await item("Opened Sunday afternoon").waitFor();
    await tap("Scene");
    await tap("Swift");
    await tap("Files (6)");
    await tap("Sources/ShakerExamples/LivingRoom.swift");
    await item("Draft preview").waitFor();
    assert.equal(await item("Unsaved").count(), 0);
    if (process.env.PROOF) await page.screenshot({path:join(process.env.PROOF, "phone-draft-saved.png")});
    await tap("Edit Draft");
    assert.equal(await editor.inputValue(), changed);
    await tap("Done");

    async function download(label, extension) {
      await tap("Scene");
      await tap("Export");
      const [file] = await Promise.all([page.waitForEvent("download"), tap(label)]);
      assert.equal(file.suggestedFilename(), "Sunday afternoon." + extension);
      return await file.path();
    }
    const project = JSON.parse(readFileSync(await download("Project", "shaker"), "utf8"));
    const path = "Sources/ShakerExamples/LivingRoom.swift";
    assert.equal(project.sources[path], original);
    assert.equal(project.drafts[path], changed);
    const zip = await download("Export site", "zip");
    const entries = execFileSync("unzip", ["-Z1", zip], {encoding:"utf8"});
    assert.doesNotMatch(entries, /\.(swift|shaker)$/im);
    const scene = JSON.parse(execFileSync("unzip", ["-p", zip, "scene.json"],
      {encoding:"utf8", maxBuffer:64 * 1024 * 1024})).document;
    assert.deepEqual(scene.sources, {});
    assert.equal(scene.drafts, undefined);
    assert.deepEqual(scene.scene, project.scene);
    console.log("Saved and reopened the draft. Only the editable project included Swift.");
    await tap("Scene");
    await tap("Open");
    await tap("Watch");
    await tap("Play");
    await item("Pause").waitFor();
    await page.setViewportSize({width:844,height:390});
    await tap("Pause");
    await tap("Objects");
    await item("HIERARCHY").waitFor();
    await tap("‹ Projects");
    await item("Counter").waitFor();
    assert.deepEqual(errors, []);
  } finally {
    await browser.close();
  }
}
main().catch(error => { console.error(error); process.exitCode=1; });
