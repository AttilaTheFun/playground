// Inert declarations, no compiler or package dependencies. This checks
// the real SwiftUI inspector, generated service bindings and IndexedDB.
// For the built-in templates, pass SITE --design or SITE --album and an optional evidence directory.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { chromium } = require("playwright-core");
const site = path.resolve(process.argv[2]);
const files = {
  "Package.swift": `import PackageDescription
let package = Package(name: "Planets", targets: [.executableTarget(name: "Solar")])`,
  "Editor.swift": `import ShakerEditorDescription
let editors = EditorConfiguration(editors: [.source, .image, .audio], navigator: .content)`,
  "Sources/Solar/Art.swift": `import ShakerEditor
import ShakerMedia
#Editor("Image") {
    ImageRecipe(source: .gradient(width: 96, height: 64, first: 255, last: 65535), effects: [], frozen: nil)
}`,
  "Sources/Solar/Chime.swift": `import ShakerEditor
import ShakerMedia
#Editor("Audio") {
    AudioRecipe(source: .tone(frequency: 440, duration: 1.0, wave: .sine), effects: [], frozen: nil)
}`,
  "Sources/Solar/Planet.swift": `@Editable struct Planet {
    @Editable(value: 9.81, range: 0...20) var gravity: Float
    @Editable(value: 2) var ringCount: Int
    @Editable(value: true) var visible: Bool
    @Editable(value: "Earth") var title: String
}`,
  "Sources/Solar/Home.swift": `// One instance
#Editor("Home") { Planet() }
`,
};

// Read stored entries from the test fixture and the browser's own export.
function stored(zip, path) {
  for (let offset = 0; zip.readUInt32LE(offset) === 0x04034b50;) {
    const length = zip.readUInt32LE(offset + 18);
    const name = offset + 30, end = name + zip.readUInt16LE(offset + 26);
    const payload = end + zip.readUInt16LE(offset + 28);
    if (zip.toString("utf8", name, end) === path) return zip.subarray(payload, payload + length);
    offset = payload + length;
  }
  throw Error("Missing ZIP entry " + path);
}

async function test() {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "shaker-content-"));
  const browser = await chromium.launch({ executablePath: process.env.CHROMIUM });
  const errors = [];
  const capture = async name => {
    if (process.argv[4]) {
      fs.mkdirSync(process.argv[4], { recursive: true });
      await page.screenshot({ path: path.join(process.argv[4], name + ".png") });
    }
  };
  const page = await browser.newPage({ viewport: { width: 1280, height: 850 }, serviceWorkers: "block" });
  const origin = "https://shaker.invalid";
  const text = value => page.getByText(value, { exact: true }).first();
  const action = value => page.getByLabel(value, { exact: true }).first();
  const studio = name => page.getByTestId("studio-" + name);
  const viewport = page.locator('img[src^="blob:"]').first();
  const imageReady = previous => page.waitForFunction(previous =>
    [...document.images].some(image => image.src.startsWith("blob:") && image.src !== previous &&
      image.naturalWidth > 200 && image.naturalHeight > 200), previous, { timeout: 20_000 });
  const chooseStudio = async (menu, name) => {
    await studio(menu).click();
    await page.getByRole("menuitem", { name, exact: true }).click();
  };
  const studioValue = (control, value) => page.waitForFunction(([control, value]) =>
    document.querySelector('[data-testid="studio-' + control + '"]')?.getAttribute("aria-valuetext") === value,
    [control, value]);
  async function compactStudio(orientation, height) {
    await studioValue("tool", "Orbit");
    await studio("object").click({ trial: true });
    await imageReady("");
    const frame = await viewport.boundingBox();
    for (const control of ["tool", "camera", "wire", "zoom-out", "zoom-in", "object", "field-height", "value-height"]) {
      const target = studio(control);
      const box = await target.boundingBox();
      assert(box && box.width >= 44 && box.height >= 44, orientation + " " + control);
      assert(!(await target.innerText()).includes("\uFFFD"), "Missing symbol on " + control);
    }
    const inspector = await studio("object").boundingBox();
    if (orientation === "portrait") assert(inspector.y >= frame.y + frame.height);
    else assert(inspector.x >= frame.x + frame.width);
    const scene = await action("Code").inputValue();
    assert(scene.includes("Vase(height: 0.43,"));
    const count = await page.evaluate(() => window.writes.length);
    await chooseStudio("object", /^counter · Line \d+$/);
    await studioValue("object", "counter");
    await chooseStudio("object", /^Vase · Line \d+$/);
    await studioValue("object", "Vase");
    await chooseStudio("camera", "Focus");
    for (const [choice, selected] of [["Pan", "Pan"], ["Move", "Move X"], ["Y", "Move Y"], ["Orbit", "Orbit"]]) {
      await chooseStudio("tool", choice);
      await studioValue("tool", selected);
    }
    await studio("wire").click();
    await studioValue("wire", "On");
    await viewport.waitFor({ state: "hidden" });
    await capture("studio-" + orientation + "-wire");
    await studio("wire").click();
    await studioValue("wire", "Off");
    await imageReady("");
    const beforeEdit = await viewport.getAttribute("src");
    await studio("value-height").click();
    const input = studio("entry-height").locator("input");
    assert.equal(await input.inputValue(), "0.43");
    await input.fill(height);
    await text("Apply").click();
    await studioValue("field-height", height);
    await action("Undo").waitFor();
    await imageReady(beforeEdit);
    await capture("studio-" + orientation + "-edited");
    const edits = await page.evaluate(count => window.writes.slice(count), count);
    assert.deepEqual(edits, [scene.replace("Vase(height: 0.43,", "Vase(height: " + height + ",")]);
    await action("Undo").click();
    await studioValue("field-height", "0.43");
    await page.waitForFunction(scene => window.writes.at(-1) === scene, scene);
  }
  const done = async () => {
    await page.getByTestId("close-editor").click();
    await page.getByTestId("close-editor").waitFor({ state: "hidden" });
  };
  const source = value => page.waitForFunction(value => document.querySelector("textarea")?.value === value, value);
  page.setDefaultTimeout(8_000);
  page.on("pageerror", error => errors.push(error.message));
  await page.addInitScript(() => {
    window.writes = [];
    const start = AudioBufferSourceNode.prototype.start;
    window.auditions = [];
    AudioBufferSourceNode.prototype.start = function (...args) {
      start.apply(this, args);
      window.auditions.push(this);
    };
    const put = IDBObjectStore.prototype.put;
    IDBObjectStore.prototype.put = function (value, key) {
      if (this.name === "sources" && Array.isArray(key)) window.writes.push(value);
      return put.apply(this, arguments);
    };
  });
  async function playPreview(duration, tolerance = 0) {
    const index = await page.evaluate(() => window.auditions.length);
    const play = page.getByTestId("audition-play");
    await play.click();
    await page.waitForFunction(index => window.auditions[index]?.context.state === "running", index);
    const actual = await page.evaluate(index => {
      const source = window.auditions[index];
      return { seconds: source.buffer.duration, loop: source.loop };
    }, index);
    assert(Math.abs(actual.seconds - duration) <= tolerance, JSON.stringify(actual));
    assert.equal(actual.loop, false);
    assert.equal(await page.getByTestId("audition-version-0").count(), 0);
  }
  await page.route("**/*", route => {
    const request = route.request(), url = new URL(request.url());
    const file = url.pathname.slice(1) || "index.html";
    if (url.origin !== origin || file.includes("..") || request.method() !== "GET" || request.postData() != null) {
      errors.push("Unexpected request " + file);
      return route.abort();
    }
    const asset = path.join(site, file);
    return fs.existsSync(asset) ? route.fulfill({ path: asset }) : route.fulfill({ status: 404, body: "" });
  });
  const imageReadyAt = (width, height) => page.waitForFunction(([w, h]) =>
    [...document.images].some(image => image.naturalWidth === w && image.naturalHeight === h), [width, height]);
  const download = async (button, name) => {
    const [file] = await Promise.all([page.waitForEvent("download"), button.click()]);
    if (process.argv[4]) await file.saveAs(path.join(process.argv[4], name ?? path.basename(file.suggestedFilename())));
    return fs.readFileSync(await file.path());
  };
  async function creativeAlbum(withSource) {
    const name = withSource ? "Studio album" : "Visual album";
    const prefix = withSource ? "album-swift" : "album-visual";
    const entry = title => page.locator('[data-testid^="content-"]').getByText(title, { exact: true });
    const checkMode = async () => {
      if (withSource) await action("Code").waitFor();
      else await text("Open an Editor").waitFor();
      assert.equal(await page.locator('[data-testid^="content-"]').count(), 3);
      assert.equal(await page.locator("textarea").count(), Number(withSource));
      assert.equal(await page.getByTestId("product-CreativeAlbum").count(), Number(withSource));
    };
    const zip = () => download(action("Download Swift ZIP"), prefix + ".zip");
    await action("Project Options").click();
    await text("New Project…").click();
    await page.getByPlaceholder("Untitled").fill(name);
    await text(withSource ? "Creative Album with Swift Source" : "Creative Album").click();
    await capture(prefix + "-new");
    await text("Create").click();
    await text(name).waitFor();
    await action("Search projects").fill(name);
    await text(withSource ? "Visual album" : "Examples").waitFor({ state: "hidden" });
    for (const title of ["Chime", "Daybreak", "Sun Ring"]) await entry(title).waitFor();
    await checkMode();
    await capture(prefix + "-content");
    const before = await zip();
    const ring = "Sources/CreativeAlbum/SunRing.swift";
    const torus = "Sources/AlbumModels/Torus.swift";
    const resized = stored(before, ring).toString().replace("Torus(radius: 0.72)", "Torus(radius: 0.84)");
    const image = "Sources/CreativeAlbum/Daybreak.swift";
    const members = ["Sources/CreativeAlbum/AlbumResources.swift", "Sources/CreativeAlbum/Chime.swift", image, ring];
    if (withSource) {
      const opening = await action("Code").inputValue();
      assert(members.some(path => stored(before, path).toString() === opening), "Open the first library target");
    }
    const original = stored(before, image).toString();
    const edited = original.replace(".saturation(1.1),", ".saturation(1.1),\n            .rotateRight,");
    assert.notEqual(original, edited);
    const version = await page.locator('meta[name="isomer-version"]').getAttribute("content");
    const rule = version.endsWith(".0") ? "from" : "exact";
    assert(stored(before, "Package.swift").toString().includes(rule + ': "' + version + '"'));
    assert.equal(stored(before, "Editor.swift").toString().includes(".source"), withSource);

    await entry("Chime").click();
    await text("Chime.wav").waitFor();
    await playPreview(0.65, 0.01);
    await capture(prefix + "-chime");
    await done();
    await entry("Sun Ring").click();
    await studioValue("field-radius", "0.72");
    await imageReady("");
    await page.setViewportSize({ width: 390, height: 844 });
    await studio("value-radius").click();
    const frame = await viewport.getAttribute("src");
    await studio("entry-radius").locator("input").fill("0.84");
    await text("Apply").click();
    await studioValue("field-radius", "0.84");
    await imageReady(frame);
    assert.equal(await page.evaluate(() => window.writes.at(-1)), resized);
    if (withSource) await source(resized);
    else assert.equal(await page.locator("textarea").count(), 0);
    await capture(prefix + "-ring");
    await page.setViewportSize({ width: 1280, height: 850 });
    await done();
    await entry("Daybreak").click();
    await imageReadyAt(360, 216);
    await action("Open With").click();
    const menu = page.getByText("Image Editor", { exact: true }).last();
    await menu.click({ trial: true });
    await capture(prefix + "-open-with");
    assert.equal(await text("Swift Source").count(), Number(withSource));
    await menu.click();
    const count = await page.evaluate(() => window.writes.length);
    await text("Add Effect").click();
    await text("Rotate Right").click();
    await imageReadyAt(216, 360);
    await action("Undo").click();
    await imageReadyAt(360, 216);
    await action("Redo").click();
    await imageReadyAt(216, 360);
    assert.deepEqual(await page.evaluate(n => window.writes.slice(n), count), [edited, original, edited]);
    await capture(prefix + "-edited");
    await done();
    await page.reload();
    await entry("Daybreak").waitFor();
    await checkMode();
    const after = await zip();
    assert.equal(stored(after, ring).toString(), resized);
    assert(stored(after, torus).equals(stored(before, torus)));
    assert.equal(stored(after, image).toString(), edited);
    for (const resource of ["Chime.wav", "Daybreak.bmp"]) {
      const path = "Resources/CreativeAlbum/" + resource;
      assert(stored(after, path).equals(stored(before, path)));
    }
    await entry("Daybreak").click();
    await imageReadyAt(216, 360);
    await done();

    // Start each source-off check in the only editable Swift file, Editor.swift.
    // Selecting any other file must replace its text area with the gallery.
    await text("Files").click();
    await page.getByTestId("swift-file-Package.swift").waitFor();
    await capture(prefix + "-files");
    for (const path of ["Package.swift", torus, "Tests/CreativeAlbum/AlbumTests.swift", ...members]) {
      if (!withSource) {
        await text("Configure Editors").click();
        await source(stored(after, "Editor.swift").toString());
      }
      const row = page.getByTestId("swift-file-" + path);
      if (await row.count()) await row.click();
      else {
        await action("Open Quickly").click();
        await page.getByPlaceholder("Find a file").fill(path);
        await page.getByText(path, { exact: true }).last().click();
        await row.waitFor();
      }
      if (withSource) await source(stored(after, path).toString());
      else {
        await text("Open an Editor").waitFor();
        assert.equal(await page.locator("textarea").count(), 0, path);
      }
    }
    await capture(prefix + "-ring-file");
    if (withSource) {
      await page.getByLabel(/^Edit Sun Ring at line \d+$/).click();
      await studioValue("field-radius", "0.84");
      await done();
    }
  }
  async function designWorkshop() {
    const design = name => page.locator('[data-testid^="content-"]').getByText(name, { exact: true });
    // One completed gesture, Undo and Redo must each save exactly one source transaction.
    const edit = async (before, after, change) => {
      const original = await action("Code").inputValue();
      const updated = original.replace(before, after);
      assert.notEqual(original, updated);
      const count = await page.evaluate(() => window.writes.length);
      const saved = value => page.waitForFunction(value => window.writes.at(-1) === value, value);
      await change();
      await saved(updated);
      await action("Undo").click();
      await saved(original);
      await action("Redo").click();
      await saved(updated);
      await source(updated);
      await action("Undo").waitFor();
      assert.deepEqual(await page.evaluate(n => window.writes.slice(n), count), [updated, original, updated]);
      return updated;
    };
    await page.goto(origin);
    await action("Project Options").click();
    await text("New Project…").click();
    await page.getByPlaceholder("Untitled").fill("Bench");
    await text("Design Workshop").click();
    await capture("design-new");
    await text("Create").click();
    await text("Bench").waitFor();
    await design("Mounting Plate").click();
    const width = page.getByTestId("fabrication-width").locator("input");
    await width.waitFor();
    const plate = await edit("MountingPlate()", "MountingPlate(width: 128.0)", async () => {
      await width.fill("128");
      await text("Apply").click();
    });
    await text("Rotate").waitFor();
    await capture("design-plate");
    await text("Plan (mm)").click();
    await text("Rotate").waitFor({ state: "hidden" });
    await capture("design-plan");
    const part = await download(page.getByTestId("export-design"));
    const stl = stored(part, "MountingPlate.stl");
    assert.equal(stl.length, 84 + 50 * stl.readUInt32LE(80));
    let maxX = -Infinity;
    for (let i = 84; i < stl.length; i += 50) {
      for (const offset of [12, 24, 36]) maxX = Math.max(maxX, stl.readFloatLE(i + offset));
    }
    assert.equal(maxX, 128);
    const dxf = stored(part, "MountingPlate.dxf").toString();
    assert(dxf.includes("\n128.0\n"));
    assert.equal(dxf.match(/\nCIRCLE\n/g).length, 4);
    await done();

    await design("Signal Indicator").click();
    await text("Series resistor").waitFor();
    const board = await edit("IndicatorBoard()", "IndicatorBoard(r1X: 28, r1Y: 12)", async () => {
      // Wait for the modal to settle. The first 470 is a source token behind it.
      await action("Increase X").click({ trial: true });
      const r = await page.getByText("470", { exact: true }).last().boundingBox();
      const x = r.x + r.width / 2, y = r.y + r.height / 2;
      await page.mouse.move(x, y);
      await page.mouse.down();
      await page.mouse.move(x + 34, y + 34, { steps: 8 }); // 2 mm per axis at 1280 × 850
      await page.mouse.up();
    });
    await capture("design-pcb");
    await text("Schematic").click();
    await text("Select a symbol to edit its part.").waitFor();
    await capture("design-schematic");
    const circuit = await download(page.getByTestId("export-design"));
    assert(stored(circuit, "Board.svg").toString().includes('cx="23.0" cy="12.0"'));
    assert(stored(circuit, "Parts.csv").toString().includes("R1,Series resistor,470 Ω,28,12"));
    const { nets } = JSON.parse(stored(circuit, "Netlist.json"));
    assert.deepEqual(nets[0].route.at(-1), [23, 12]);
    assert.deepEqual(nets[1].route[0], [33, 12]);
    await done();
    await source(board);
    await design("Signal Indicator").scrollIntoViewIfNeeded();
    await capture("design-source");
    const icons = await page.locator('[data-testid^="content-"]').filter({ hasText: /Mounting Plate|Signal Indicator/ })
      .locator("svg path").evaluateAll(paths => paths.map(path => path.getAttribute("d")));
    assert.equal(new Set(icons).size, 2, "Part and circuit should have distinct symbols");

    await page.reload();
    const zip = await download(action("Download Swift ZIP"));
    assert.equal(stored(zip, "Sources/Designs/MountingPlate.swift").toString(), plate);
    assert.equal(stored(zip, "Sources/Designs/SignalIndicator.swift").toString(), board);
    await action("Project Options").click();
    const archive = page.waitForEvent("filechooser");
    await text("Open Swift ZIP…").click();
    await (await archive).setFiles({ name: "Bench.zip", mimeType: "application/zip", buffer: zip });
    await text("Bench (2)").waitFor();
    for (const [name, edited] of [["Mounting Plate", plate], ["Signal Indicator", board]]) {
      await design(name).nth(1).click();
      await page.getByTestId("export-design").waitFor();
      assert.equal(await action("Code").inputValue(), edited);
      await page.setViewportSize({ width: 390, height: 844 });
      // GeometryReader redraws the paths asynchronously after a resize.
      await page.waitForFunction(() => [...document.querySelectorAll("svg path")].some(path => {
        const r = path.getBoundingClientRect();
        return r.width > 180 && r.height > 40 && r.left >= 0 && r.right <= innerWidth;
      }));
      const button = await page.getByTestId("export-design").boundingBox();
      assert(button && button.x >= 0 && button.x + button.width <= 390 && button.y + button.height <= 844);
      await capture(name === "Mounting Plate" ? "design-compact-plate" : "design-compact-pcb");
      await page.setViewportSize({ width: 1280, height: 850 });
      await done();
    }
  }
  try {
    if (process.argv[3] === "--album") {
      await page.goto(origin);
      await creativeAlbum(false);
      await creativeAlbum(true);
      assert.deepEqual(errors, []);
      console.log("Creative Album templates, three visual editors, source visibility, Undo, Redo and reload passed.");
      return;
    }
    if (process.argv[3] === "--design") {
      await designWorkshop();
      assert.deepEqual(errors, []);
      console.log("Design Workshop creation, plate and PCB edits, Undo, Redo, exports, reload and ZIP round trip passed.");
      return;
    }
    for (const [name, data] of Object.entries(files)) {
      fs.mkdirSync(path.dirname(path.join(root, name)), { recursive: true });
      fs.writeFileSync(path.join(root, name), data);
    }
    await page.setViewportSize({ width: 390, height: 844 });
    await page.goto(origin);
    await text("Examples").click();
    await page.locator('[data-testid^="content-"]').getByText("Falling Vase", { exact: true }).click();
    await compactStudio("portrait", "0.37");
    await done();
    const compactButton = page.getByTestId("compact-launches").getByRole("button").first();
    await compactButton.waitFor();
    assert((await compactButton.boundingBox()).height >= 44);
    await compactButton.click();
    await studio("tool").waitFor();
    await page.setViewportSize({ width: 844, height: 390 });
    await compactStudio("landscape", "0.4");
    await done();
    console.log("Portrait and landscape Studio menus, selection, wireframe, exact edits and undo passed.");
    await page.setViewportSize({ width: 1280, height: 850 });
    await page.reload();
    await action("Choose Product").waitFor();
    await text("Examples").click();
    await action("Project Options").click();
    const choose = page.waitForEvent("filechooser");
    await text("Open…").click();
    await (await choose).setFiles(root);
    await text("Home").click();
    await text("Gravity").waitFor();
    const slider = page.locator('input[type="range"]').first();
    const rect = await slider.boundingBox();
    assert(rect && rect.width > 80);
    await page.mouse.move(rect.x + rect.width * 0.49, rect.y + rect.height / 2);
    await page.mouse.down();
    await page.mouse.move(rect.x + rect.width * 0.75, rect.y + rect.height / 2, { steps: 15 });
    await page.mouse.up();
    await action("Undo").waitFor();
    const writes = await page.evaluate(() => window.writes);
    assert.equal(writes.length, 1);
    assert.match(writes[0], /Planet\(gravity: 1[45]/);
    await action("Undo").click();
    await action("Redo").waitFor();
    await action("Open With").click();
    await text("Swift Source").click();
    await source(files["Sources/Solar/Home.swift"]);
    await action("Edit Home at line 2").click();
    await text("Defaults").click();
    const field = page.getByPlaceholder("Ring Count");
    await field.fill("7");
    await field.press("Enter");
    await page.waitForFunction(() => window.writes.at(-1)?.includes("value: 7"));
    await done();
    await text("Files").click();
    await text("Planet.swift").click();
    const edited = files["Sources/Solar/Planet.swift"].replace("value: 2", "value: 7");
    await source(edited);
    await page.reload();
    await source(edited);
    await text("Content").click();
    await text("Home").click();
    await text("Gravity").waitFor();
    assert.equal(fs.readFileSync(path.join(root, "Sources/Solar/Planet.swift"), "utf8"), files["Sources/Solar/Planet.swift"]);
    // Image and audio recipes are validated as whole Swift files.
    await done();
    await text("Art").click();
    await text("Download BMP").waitFor();
    await imageReadyAt(96, 64);
    await text("Add Effect").click();
    await text("Rotate Right").click();
    await imageReadyAt(64, 96);
    await text("Freeze").click();
    await text("Unfreeze").waitFor();
    const frozen = await page.evaluate(() => window.writes.at(-1));
    assert.match(frozen, /source: \.gradient\(width: 96, height: 64/);
    assert.match(frozen, /frozen: \.rgb\(width: 64, height: 96/);
    await action("Undo").click();
    await text("Freeze").waitFor();
    const bmp = page.waitForEvent("download");
    await text("Download BMP").click();
    const picture = fs.readFileSync(await (await bmp).path());
    assert.equal(picture.toString("ascii", 0, 2), "BM");
    assert.equal(picture.readUInt32LE(18), 64);
    const importing = page.waitForEvent("filechooser");
    await text("Import Image…").click();
    await (await importing).setFiles({ name: "Picture.bmp", mimeType: "image/bmp", buffer: picture });
    await text("Embedded RGB image").waitFor();
    await done();
    await text("Chime").click();
    await playPreview(1);
    await page.getByTestId("audition-play").filter({ hasText: "Pause" }).click();
    await text("Add Effect").click();
    await text("Fade Out").click();
    await page.waitForFunction(() => window.writes.at(-1)?.includes(".fadeOut("));
    await text("Fade out (s)").waitFor();
    const wav = page.waitForEvent("download");
    await text("Download WAV").click();
    const sound = fs.readFileSync(await (await wav).path());
    assert.equal(sound.toString("ascii", 0, 4), "RIFF");
    assert.equal(sound.readUInt32LE(24), 44100);
    assert(Math.abs(sound.readInt16LE(sound.length - 40)) < 500);
    assert.equal(fs.readFileSync(path.join(root, "Sources/Solar/Art.swift"), "utf8"), files["Sources/Solar/Art.swift"]);
    await done();
    if (process.argv[3]) {
      const zip = fs.readFileSync(process.argv[3]);
      const bmp = "Sources/Studio/Resources/Tile.bmp", wav = "Resources/Studio/Tap.wav";
      await action("Project Options").click();
      const archive = page.waitForEvent("filechooser");
      await text("Open Swift ZIP…").click();
      await (await archive).setFiles({ name: "Media.zip", mimeType: "application/zip", buffer: zip });
      await text("Open an Editor").waitFor();
      assert.equal(await page.locator("textarea").count(), 0);
      assert.equal(await page.getByTestId("product-Studio").count(), 0);
      await capture("visual-documents");
      await text("Configure Editors").click();
      await page.waitForFunction(() => document.querySelector("textarea")?.value.includes("[.image, .audio]"));
      const visual = name => page.getByTestId("open-document-recipe:Sources/Studio/" + name + ".swift");
      await action("New Media").click();
      await page.getByTestId("new-media-source").waitFor();
      const nameField = page.getByPlaceholder("Document name");
      const create = page.getByTestId("new-media-create");
      await nameField.click(); // Wait for the sheet to settle before measuring.
      const initialPosition = await create.boundingBox();
      const duplicate = text("That name is already in use.");
      await nameField.fill("Mosaic");
      await duplicate.waitFor();
      assert.equal((await create.boundingBox()).y, initialPosition.y);
      await nameField.fill("Star Field");
      await duplicate.waitFor({ state: "hidden" });
      assert.equal((await create.boundingBox()).y, initialPosition.y);
      assert.equal(await text("Sources/Studio/Star Field.swift").count(), 0);
      await capture("new-media");
      await create.click();
      await imageReadyAt(320, 200);
      const generated = page.waitForEvent("download");
      await text("Download BMP").click();
      const photo = fs.readFileSync(await (await generated).path());
      assert(photo.length > 65536);
      const upload = page.waitForEvent("filechooser");
      await text("Import Image…").click();
      await (await upload).setFiles({ name: "Photo.bmp", mimeType: "image/bmp", buffer: photo });
      await page.waitForFunction(() => window.writes.at(-1)?.includes("/Import-"));
      const photoRecipe = await page.evaluate(() => window.writes.at(-1));
      await done();
      await visual("Mosaic").click();
      await text(path.basename(bmp)).waitFor();
      await imageReadyAt(80, 52);
      await text("Add Effect").click();
      await text("Rotate Right").click();
      await imageReadyAt(52, 80);
      await text("Crop…").click();
      await text("Full Image").waitFor();
      // GeometryReader first proposes the full window. Wait until the
      // fitted 52×80 image is laid out inside the 300-point crop canvas.
      await page.waitForFunction(() => [...document.images].some(image =>
        image.naturalWidth === 52 && image.naturalHeight === 80 && image.height === 300));
      const cropImage = await page.evaluate(() => [...document.images]
        .find(image => image.naturalWidth === 52 && image.naturalHeight === 80).getBoundingClientRect().toJSON());
      assert(Math.abs(cropImage.width - 195) < 1);
      const beforeCrop = await page.evaluate(() => window.writes.length);
      await page.mouse.move(cropImage.x + cropImage.width * 0.1, cropImage.y + cropImage.height * 0.1);
      await page.mouse.down();
      await page.mouse.move(cropImage.x + cropImage.width * 0.27, cropImage.y + cropImage.height * 0.27, { steps: 8 });
      await page.mouse.up();
      await page.waitForFunction(() => +document.querySelector('input[placeholder="Left"]').value > 10);
      const cropSize = await page.evaluate(() => ["Width", "Height"].map(label =>
        +document.querySelector('input[placeholder="' + label + '"]').value));
      assert(cropSize[0] < 42 && cropSize[1] < 64);
      assert.equal(await page.evaluate(() => window.writes.length), beforeCrop);
      await capture("crop-after-drag");
      await text("Square").click();
      await text("Apply Crop").click();
      await imageReadyAt(52, 52);
      assert.equal(await page.evaluate(() => window.writes.length), beforeCrop + 1);
      await action("Undo").click();
      await imageReadyAt(52, 80);
      await action("Redo").click();
      await imageReadyAt(52, 52);
      const reference = (source, key) => {
        const line = source.split("\n").find(line => line.includes(key + ": .resource"));
        const path = line.match(/\.resource\("([^"]+)"\)/)[1];
        assert.match(path, /^Sources\/Studio\/Resources\/(Render|Import)-[0-9a-f-]+\.(bmp|wav)$/);
        return path;
      };
      await text("Freeze").click();
      await text("Unfreeze").waitFor();
      assert.equal(await text("Add Effect").count(), 0);
      const beforeFlatten = await page.evaluate(() => window.writes.at(-1));
      assert(beforeFlatten.includes(bmp) && beforeFlatten.includes(".crop("));
      const frozenPath = reference(beforeFlatten, "frozen");
      await text("Flatten…").click();
      await text("Cancel").click();
      await text("Unfreeze").waitFor();
      assert.equal(await page.evaluate(() => window.writes.at(-1)), beforeFlatten);
      await text("Flatten…").click();
      await text("Flatten").click();
      await text("Freeze").waitFor();
      const flattened = await page.evaluate(() => window.writes.at(-1));
      const flatPath = reference(flattened, "source");
      assert.notEqual(frozenPath, flatPath);
      await action("Undo").click();
      await text("Unfreeze").waitFor();
      assert.equal(await page.evaluate(() => window.writes.at(-1)), beforeFlatten);
      await action("Redo").click();
      await text(path.basename(flatPath)).waitFor();
      await done();
      await visual("Signal").click();
      await text(path.basename(wav)).waitFor();
      await playPreview(0.25);
      await text("Add Effect").click();
      await text("Reverse").click();
      await page.waitForFunction(() => window.writes.at(-1)?.includes(".reverse"));
      assert(sound.length > 65536);
      const media = page.waitForEvent("filechooser");
      await text("Import WAV…").click();
      await (await media).setFiles({ name: "Signal.wav", mimeType: "audio/wav", buffer: sound });
      await page.waitForFunction(() => window.writes.at(-1)?.includes("/Import-"));
      const soundPath = reference(await page.evaluate(() => window.writes.at(-1)), "source");
      await text(path.basename(soundPath)).waitFor();
      await page.reload();
      await visual("Signal").click();
      await text(path.basename(soundPath)).waitFor();
      await done();
      const downloading = page.waitForEvent("download");
      await action("Download Swift ZIP").click();
      const updated = fs.readFileSync(await (await downloading).path());
      for (const name of [bmp, wav]) assert(stored(updated, name).equals(stored(zip, name)));
      assert.equal(stored(updated, "Sources/Studio/Star Field.swift").toString(), photoRecipe);
      assert(stored(updated, reference(photoRecipe, "source")).equals(photo));
      const mosaic = stored(updated, "Sources/Studio/Mosaic.swift").toString();
      assert.equal(mosaic, flattened);
      assert(!mosaic.includes(bmp) && !mosaic.includes(".crop("));
      assert.equal(stored(updated, flatPath).readUInt32LE(18), 52);
      assert.equal(stored(updated, flatPath).readUInt32LE(22), 52);
      assert(stored(updated, frozenPath).equals(stored(updated, flatPath)));
      assert(stored(updated, soundPath).equals(sound));
      const signal = stored(updated, "Sources/Studio/Signal.swift").toString();
      assert(signal.includes(".reverse") && signal.includes(soundPath));
      await action("Project Options").click();
      const reimport = page.waitForEvent("filechooser");
      await text("Open Swift ZIP…").click();
      await (await reimport).setFiles({ name: "Updated.zip", mimeType: "application/zip", buffer: updated });
      await text("Snapshots (2)").waitFor();
      await visual("Star Field").waitFor();
      await visual("Mosaic").click();
      await text(path.basename(flatPath)).waitFor();
      await imageReadyAt(52, 52);
      await done();
      console.log("Visual documents, crop gestures, imports, freeze, flatten, undo, reload and ZIP round trip passed.");
    }
    // Start from a shared #Editor and navigate back to the declaration.
    // The edits belong to its scene, independently of the chosen product.
    await action("Project Options").click();
    await text("Open Examples").click();
    await page.getByTestId("product-2048").click();
    await page.waitForFunction(() => document.querySelector("textarea")?.value.includes("struct Game2048App"));
    const studios = ["Falling Vase", "Living Room", "Solstice Print", "Pocket Watch", "Crown & Bow", "Midnight Suede"];
    const editor = name => page.locator('[data-testid^="content-"]').getByText(name, { exact: true });
    for (const name of studios) await editor(name).waitFor();
    // Saved poses come from immutable resources. They remain after a
    // supported literal edit, and disappear after an unrelated change.
    for (const [name, count] of [["Living Room", 95], ["Pocket Watch", 407]]) {
      await editor(name).click();
      const label = page.getByText(new RegExp(count + " read-only parts from a saved pose"));
      await label.waitFor({ timeout: 25_000 });
      await text("Hide context").click();
      await text("Show context").click();
      if (name === "Pocket Watch") {
        const height = page.locator('input[type="range"]').nth(1);
        const track = await height.boundingBox();
        await page.mouse.click(track.x + track.width * 0.62, track.y + track.height / 2);
        await action("Undo").waitFor();
        await label.waitFor();
        await action("Undo").click();
        await action("Redo").waitFor();
        await label.waitFor();
      }
      await done();
    }
    const model = await action("Code").inputValue();
    const note = "\n// Unrelated source edit";
    await action("Code").fill(model + note);
    await page.waitForFunction(note => window.writes.at(-1)?.endsWith(note), note);
    await editor("Pocket Watch").click();
    await page.getByText(/saved Studio context is unavailable or out of date/).first().waitFor();
    await text("Focus").waitFor();
    assert.equal(await text("Hide context").count(), 0);
    await done();
    await action("Code").fill(model);
    await page.waitForFunction(model => window.writes.at(-1) === model, model);
    await editor("Pocket Watch").click();
    await text("Hide context").waitFor();
    await done();
    await editor(studios[0]).click();
    await text("Focus").waitFor();
    await action("Open With").click();
    await text("Show Declaration").click();
    await page.waitForFunction(() => document.querySelector("textarea")?.value.includes('Countertop.scene()'));
    for (const [i, name] of studios.entries()) await action("Edit " + name + " at line " + (8 + i)).waitFor();
    const aligned = start => page.waitForFunction(start => {
      const field = document.querySelector('textarea[aria-label="Code"]');
      const rows = document.querySelectorAll('[data-aligned] [data-testid^="source-line-"]');
      const style = getComputedStyle(field);
      const top = field.getBoundingClientRect().top + field.clientTop + parseFloat(style.paddingTop) - field.scrollTop;
      return rows.length === 6 && [...rows].every((row, i) => {
        const rect = row.getBoundingClientRect();
        const expected = top + (start + i - 0.5) * parseFloat(style.lineHeight);
        return Math.abs(expected - rect.top - rect.height / 2) < 1;
      });
    }, start);
    await aligned(8);
    const code = action("Code"), declaration = await code.inputValue();
    await code.fill("// Scroll test\n".repeat(80) + declaration + "\n".repeat(80));
    await action("Edit Falling Vase at line 88").waitFor();
    for (const lines of [78, 82]) {
      await code.evaluate((field, lines) => { field.scrollTop = parseFloat(getComputedStyle(field).lineHeight) * lines; }, lines);
      await aligned(88);
    }
    await action("Edit Falling Vase at line 88").click();
    await text("Focus").waitFor();
    await action("Open With").click();
    await text("Show Declaration").click();
    await code.fill(declaration);
    await action("Edit Falling Vase at line 8").waitFor();
    await aligned(8);
    await action("Edit Falling Vase at line 8").click();
    await text("Focus").waitFor();
    await imageReady("");
    const first = await viewport.getAttribute("src");
    const frame = await viewport.boundingBox();
    await page.mouse.move(frame.x + frame.width / 2, frame.y + frame.height / 2);
    await page.mouse.down();
    await page.mouse.move(frame.x + frame.width * 0.57, frame.y + frame.height * 0.6, { steps: 5 });
    await page.mouse.up();
    await imageReady(first);
    await text("Wire").click();
    await text("Solid").waitFor();
    await viewport.waitFor({ state: "hidden" });
    await text("Move G").click();
    const beforeMove = await page.evaluate(() => window.writes.length);
    await page.mouse.move(frame.x + frame.width / 2, frame.y + frame.height / 2);
    await page.mouse.down();
    await page.mouse.move(frame.x + frame.width * 0.64, frame.y + frame.height / 2, { steps: 8 });
    await page.mouse.up();
    await action("Undo").waitFor();
    const moved = await page.evaluate(() => window.writes);
    assert.equal(moved.length, beforeMove + 1);
    const position = ".positioned([0.32, 0.9, 0.12])";
    assert(moved.at(-1).includes("Vase(height:") && !moved.at(-1).includes(position));
    await action("Undo").click();
    await action("Redo").waitFor();
    assert((await page.evaluate(() => window.writes.at(-1))).includes(position));
    await text("height").waitFor();
    const height = page.locator('input[type="range"]').first();
    await height.scrollIntoViewIfNeeded();
    const bounds = await height.boundingBox();
    await page.mouse.click(bounds.x + bounds.width * 0.6, bounds.y + bounds.height / 2);
    await action("Undo").waitFor({ timeout: 20_000 });
    await action("Open With").click();
    await text("Swift Source").click();
    const changed = await action("Code").inputValue();
    assert(changed.includes("Vase(height:") && !changed.includes("Vase(height: 0.43,"));
    await action("Undo").click();
    await page.waitForFunction(() => document.querySelector("textarea")?.value.includes("Vase(height: 0.43,"));
    assert.deepEqual(errors, []);
    console.log("Content, inspector, slider transaction, undo, gutter, cross-file default, reload, media and editable 3D Studio passed.");
  } catch (error) {
    if (["--design", "--album"].includes(process.argv[3])) await capture(process.argv[3].slice(2) + "-failure");
    console.error(errors, (await page.locator("body").innerText()).slice(0, 900));
    throw error;
  } finally {
    await browser.close();
    fs.rmSync(root, { recursive: true, force: true });
  }
}
test().catch(error => { console.error(error); process.exitCode = 1; });
