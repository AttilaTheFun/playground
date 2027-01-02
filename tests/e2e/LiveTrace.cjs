// node tests/e2e/LiveTrace.cjs <site/app> [optional evidence folder]
// Drive the installed app from the Creative Album, including its Wasm worker.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { chromium } = require("playwright-core");

async function test() {
  const site = path.resolve(process.argv[2]);
  const proof = process.argv[3] && path.resolve(process.argv[3]);
  if (proof) fs.mkdirSync(proof, { recursive: true });
  const browser = await chromium.launch({ executablePath: process.env.CHROMIUM });
  const page = await browser.newPage({ viewport: { width: 1280, height: 850 }, serviceWorkers: "block" });
  const origin = "https://shaker.invalid";
  const errors = [];
  const workers = [];
  const item = value => page.getByText(value, { exact: true }).first();
  const action = name => page.getByLabel(name, { exact: true }).first();
  const daybreak = page.locator('[data-testid^="content-"]').getByText("Daybreak", { exact: true });
  const capture = async name => {
    if (proof) await page.screenshot({ path: path.join(proof, name + ".png") });
  };
  const count = () => page.evaluate(() => window.recipes.length);
  const next = async expected => {
    await page.waitForFunction(n => window.recipes.length >= n, expected);
    await page.getByTestId("close-editor").click({ trial: true });
    assert.equal(await count(), expected);
    return page.evaluate(() => window.recipes.at(-1));
  };
  const ready = async () => {
    await page.getByText(/paths? · .*commands/).waitFor();
    await item("Apply").click({ trial: true });
  };
  const compare = async compact => {
    const before = page.getByTestId("trace-original"), after = page.getByTestId("trace-output");
    await before.waitFor();
    await after.waitFor();
    const a = await before.boundingBox(), b = await after.boundingBox();
    assert(a && b && a.width > 140 && a.height > 100);
    const picker = await item("Outlines").boundingBox();
    assert(picker && picker.y + picker.height < a.y, "The preview picker overlaps the image");
    assert(Math.abs(a.width - b.width) < 1 && Math.abs(a.height - b.height) < 1);
    assert(compact ? a.y + a.height < b.y : a.x + a.width < b.x);
    assert(a.x >= 0 && b.x + b.width <= page.viewportSize().width);
  };
  const download = async (control, name, binary = false, evidence = name) => {
    const [file] = await Promise.all([page.waitForEvent("download"), control.click()]);
    assert.equal(file.suggestedFilename(), name);
    if (proof) await file.saveAs(path.join(proof, evidence));
    return fs.readFileSync(await file.path(), binary ? null : "utf8");
  };
  const upload = async (buffer, type) => {
    const [picker] = await Promise.all([page.waitForEvent("filechooser"), item("Import Image…").click()]);
    assert.match(await picker.element().getAttribute("accept"), /image\/png,image\/jpeg/);
    await picker.setFiles({ name: "Badge." + type, mimeType: "image/" + type, buffer });
  };
  try {
    page.setDefaultTimeout(15_000);
    page.on("pageerror", error => errors.push(error.message));
    page.on("worker", worker => workers.push(worker.url()));
    await page.addInitScript(() => {
      window.recipes = [];
      const put = IDBObjectStore.prototype.put;
      IDBObjectStore.prototype.put = function (text, key) {
        if (this.name === "sources" && Array.isArray(key) && typeof text === "string" &&
            text.includes('#Editor("Image")')) window.recipes.push(text);
        return put.apply(this, arguments);
      };
    });
    await page.route("**/*", route => {
      const request = route.request(), url = new URL(request.url());
      const asset = path.resolve(site, url.pathname.slice(1) || "index.html");
      if (url.origin !== origin || !asset.startsWith(site + path.sep) || request.method() !== "GET") {
        errors.push("Unexpected request " + request.url());
        return route.abort();
      }
      return fs.existsSync(asset) ? route.fulfill({ path: asset }) : route.fulfill({ status: 404 });
    });
    await page.goto(origin);
    await item("Examples").waitFor();
    await action("Project Options").click();
    await item("New Project…").click();
    await page.getByPlaceholder("Untitled").fill("Etching");
    await item("Creative Album").click();
    await item("Create").click();
    await item("Etching").waitFor();
    await daybreak.click();
    await item("Download BMP").waitFor();
    let n = await count();
    await page.getByTestId("image-live-trace").click();
    await ready();
    await item("Ink threshold").waitFor();
    await capture("ink");
    await item("Color").click();
    await item("Colors").waitFor();
    await ready();
    await compare(false);
    await capture("color");
    await page.setViewportSize({ width: 390, height: 844 });
    await ready();
    await compare(true);
    await capture("compact");
    await item("Outlines").click();
    await page.getByTestId("trace-original").waitFor({ state: "hidden" });
    await page.getByTestId("trace-output").waitFor();
    await capture("outlines");
    await item("Cancel").click();
    await item("Download BMP").waitFor();
    assert.equal(await count(), n, "Cancel wrote a recipe");
    await page.setViewportSize({ width: 1280, height: 850 });
    await page.getByTestId("image-live-trace").click();
    await item("Color").click();
    await item("Colors").waitFor();
    await ready();
    await item("Apply").click();
    await item("Edit Live Trace…").waitFor();
    const live = await next(++n);
    assert.match(live, /source: \.resource\("Resources\/CreativeAlbum\/Daybreak.bmp"\)/);
    assert.match(live, /\.saturation\(1\.1\)[\s\S]*\.trace\(TraceSettings\([^\n]+colors: 8/);
    const svg = await download(page.getByTestId("image-export-svg"), "Drawing.svg");
    assert.match(svg, /viewBox="0 0 360 216" fill-rule="evenodd"/);
    assert.equal(new Set(svg.match(/#[0-9A-F]{6}/g)).size, 8);
    assert.doesNotMatch(svg, /<image/);
    await item("Swift…").click();
    const swift = await download(item("Save Swift"), "makeDrawing.swift");
    assert.match(swift, /public func makeDrawing\(\) -> VectorImage/);
    assert.match(swift, /\.quad\(/);
    assert.doesNotMatch(swift, /resource|base64|\.bmp/);
    await item("DXF…").click();
    await page.getByPlaceholder("Millimeters per pixel").fill("0.25");
    const dxf = await download(item("Save DXF"), "Drawing.dxf");
    assert.match(dxf, /\$INSUNITS\n70\n4\n/);
    assert.equal(dxf.match(/LWPOLYLINE/g).length, svg.match(/Z/g).length);

    await item("Add Effect").click();
    await item("Invert").click();
    const inverted = await next(++n);
    await item("Edit Live Trace…").click();
    await item("Ink").click();
    await item("Ink threshold").waitFor();
    await ready();
    await item("Apply").click();
    const changed = await next(++n);
    assert.match(changed, /\.trace\([^\n]+colors: 1[\s\S]*\.invert/);
    assert.equal(changed.match(/\.trace\(/g).length, 1);
    await action("Undo").click();
    assert.equal(await next(++n), inverted);
    await action("Redo").waitFor();
    await page.getByLabel("Remove effect", { exact: true }).last().click();
    assert.equal(await next(++n), live);
    // The raster-only effect hid the export row. Its return signals that
    // the worker rendered the vector and the actions are in their final row.
    await page.getByTestId("image-export-svg").waitFor();
    await item("Freeze").click();
    await item("Unfreeze").waitFor();
    const frozen = await next(++n);
    assert.match(frozen, /frozen: \.vector\(VectorImage\(/);
    assert.match(frozen, /Daybreak\.bmp/);
    await page.getByTestId("image-export-svg").waitFor();
    await item("Flatten…").click();
    await item("Flatten").click();
    const flat = await next(++n);
    assert.match(flat, /source: \.vector\(VectorImage\(/);
    assert.doesNotMatch(flat, /\.trace\(|\.resource\(/);
    await page.getByTestId("image-edit-paths").click();
    await item("Edit Paths").waitFor();
    await action("Fill in hexadecimal").fill("8800DD");
    await item("Set Fill").click();
    const recolored = await next(++n);
    assert.match(recolored, /VectorPath\(fill: 0x8800DD/);
    const [, x, y] = recolored.match(/\.move\(([\d.]+), ([\d.]+)\)/).map(Number);
    const bounds = await page.waitForFunction(() => [...document.images].find(image =>
      image.naturalWidth === 360 && image.naturalHeight === 216)?.getBoundingClientRect().toJSON());
    const frame = await bounds.jsonValue();
    await capture("paths");
    assert(Math.abs(frame.height - 320) <= 1, "The image and editable handles must use the same scale");
    const left = frame.x + Math.max(2, Math.min(frame.width - 2, x * frame.width / 360));
    const top = frame.y + Math.max(2, Math.min(frame.height - 2, y * frame.height / 216));
    await page.mouse.move(left, top);
    await page.mouse.down();
    await page.mouse.move(left + (x < 180 ? 30 : -30), top + (y < 108 ? 18 : -18), { steps: 6 });
    assert.equal(await count(), n, "A drag wrote intermediate states");
    await page.mouse.up();
    const moved = await next(++n);
    assert.notEqual(moved, recolored);
    await action("Undo").click();
    assert.equal(await next(++n), recolored);
    await action("Redo").click();
    assert.equal(await next(++n), moved);
    await item("Back to Image").click();
    const after = await download(page.getByTestId("image-export-svg"), "Drawing.svg");
    assert.notEqual(after, svg);
    assert.match(after, /#8800DD/);
    await page.getByTestId("close-editor").click();
    await page.reload();
    await daybreak.click();
    assert.equal(await download(page.getByTestId("image-export-svg"), "Drawing.svg"), after);

    // Only the chosen file crosses the picker boundary. Use a transparent
    // test pattern and a camera JPEG with a quarter-turn orientation.
    n = await count();
    const fixtures = await page.evaluate(() => {
      function pattern(width, height, type) {
        const canvas = document.createElement("canvas");
        canvas.width = width;
        canvas.height = height;
        const context = canvas.getContext("2d");
        context.fillStyle = "rgba(241,36,0,0.5)";
        context.fillRect(width / 4, 0, width / 2, height);
        context.fillStyle = "#008800";
        context.fillRect(width / 2, height / 2, width / 2, height / 2);
        return canvas.toDataURL("image/" + type).split(",")[1];
      }
      return { png: pattern(16, 8, "png"), jpeg: pattern(1728, 864, "jpeg") };
    });
    const png = Buffer.from(fixtures.png, "base64");
    const invalid = Buffer.from(png);
    invalid.writeUInt32BE(17_000, 16);
    await upload(invalid, "png");
    await page.getByText(/Choose an uncompressed 24-bit BMP/).waitFor();
    await upload(Buffer.alloc(4 * 1024 * 1024 + 1), "png");
    await page.getByText(/exceeds the editor.*limit/).waitFor();
    assert.equal(await count(), n);
    const jpeg = Buffer.from(fixtures.jpeg, "base64");
    const orientation = Buffer.from("ffe100224578696600004d4d002a00000008000101120003000000010006000000000000", "hex");
    await upload(Buffer.concat([jpeg.subarray(0, 2), orientation, jpeg.subarray(2)]), "jpeg");
    const photo = await next(++n);
    await item("432 × 864 px").waitFor();
    await upload(png, "png");
    const added = await next(++n);
    await item("16 × 8 px").waitFor();
    const bmp = await download(item("Download BMP"), "Image.bmp", true);
    const pixel = (x, y) => {
      const offset = bmp.readUInt32LE(10) + ((7 - y) * 16 + x) * 3;
      return [bmp[offset + 2], bmp[offset + 1], bmp[offset]];
    };
    assert.deepEqual(pixel(0, 0), [255, 255, 255]);
    assert.deepEqual(pixel(15, 7), [0, 136, 0]);
    assert(pixel(6, 0).every((c, i) => Math.abs(c - [248, 145, 127][i]) <= 1));
    const imported = source => source.match(/\.resource\("(Resources\/CreativeAlbum\/Import-[a-f0-9-]+\.bmp)"\)/)[1];
    await page.getByTestId("image-live-trace").click();
    await item("Color").click();
    await ready();
    await item("Apply").click();
    const layered = await next(++n);
    assert.equal(imported(layered), imported(added));
    await page.getByTestId("image-export-svg").waitFor();
    await item("Flatten…").click();
    await item("Flatten").click();
    const flattened = await next(++n);
    assert.match(flattened, /source: \.vector/);
    const omit = item("Download ZIP Without Original");
    await omit.waitFor();
    await capture("unused-import");
    const copy = await download(omit, "Project.zip", true, "WithoutOriginal.zip");
    assert(!copy.includes(imported(added)));
    assert(copy.includes(imported(photo)));
    await action("Undo").click();
    assert.equal(await next(++n), layered);
    await omit.waitFor({ state: "hidden" });
    await action("Redo").click();
    assert.equal(await next(++n), flattened);
    await page.getByTestId("close-editor").click();
    const full = await download(action("Download Swift ZIP"), "Project.zip", true);
    assert(full.includes(imported(added)) && full.includes(imported(photo)) && full.includes(bmp));
    assert(workers.some(worker => worker.includes("audio_worker.js")), "No media worker");
    assert.deepEqual(errors, []);
    console.log("Live Trace passed on the web, including cancel, color, SVG, Swift, DXF, freeze, flatten, drag, undo, redo and reload.");
    console.log("JPEG orientation and resize, PNG alpha, size checks, ZIP omission and intact full download passed.");
  } catch (error) {
    await capture("failure");
    console.error((await page.locator("body").innerText()).slice(-1200), errors);
    throw error;
  } finally {
    await browser.close();
  }
}

test().catch(error => { console.error(error); process.exitCode = 1; });
