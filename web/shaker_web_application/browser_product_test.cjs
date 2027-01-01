// End-to-end test with the real in-browser Swift frontend and linker.
// node browser_product_test.cjs <app site> [<staged toolchain>] [<screenshot directory>]
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { chromium } = require("playwright-core");

const site = path.resolve(process.argv[2]);
const sdk = path.resolve(process.argv[3] || path.join(site, "toolchain"));
const screenshots = process.argv[4];
const origin = "https://shaker.invalid";
const entry = "Sources/Garden/GardenApp.swift", card = "Sources/Garden/PlantCard.swift";
const files = {
  "Package.swift": `// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Greenhouse",
    products: [
        .library(name: "Botany", targets: ["Botany"]),
        .executable(name: "Garden", targets: ["Garden"]),
    ],
    dependencies: [
        .package(url: "https://example.invalid/Catalog.git", from: "1.0.0"),
    ],
    targets: [
        .target(name: "Botany"),
        .executableTarget(name: "Garden"),
        .executableTarget(name: "Shop", dependencies: [
            .product(name: "Checkout", package: "Catalog"),
        ]),
    ]
)
`,
  [entry]: `import SwiftUI

private let name = "Kitchen basil"
let previewName = "Lemon thyme"

@main struct GardenApp: App {
    var body: some Scene {
        WindowGroup { PlantCard(name: name) }
    }
}
`,
  [card]: `import SwiftUI

private let name = "Evening mint"

struct PlantCard: View {
    var name: String
    @State private var watered = false

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "leaf")
                .font(.system(size: 54))
                .foregroundColor(.green)
            Text(name).font(.largeTitle)
            Text(watered ? "Watered today" : "Due today")
                .foregroundColor(.secondary)
            Button(watered ? "Undo" : "Water now") {
                watered.toggle()
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(40)
        .background(RoundedRectangle(cornerRadius: 24)
            .fill(Color.green.opacity(0.1)))
    }
}

#Preview("Morning") { PlantCard(name: previewName) }
#Preview("Evening") { PlantCard(name: name) }
`,
  "Sources/Botany/Plant.swift": "#error(\"Unrelated product\")",
  "Sources/Botany/Family.swift": "let family = \"mint\"",
  "Sources/Shop/App.swift": "#error(\"External dependency\")",
  "Tests/PlantCard.swift": "#error(\"Unrelated test\")",
};

async function check(browser, folder) {
  const desktop = { width: 1320, height: 880 };
  const context = await browser.newContext({ viewport: desktop, serviceWorkers: "block", hasTouch: true });
  const errors = [], requests = [];
  let pauseBuild;
  await context.route("**/*", async route => {
    const request = route.request(), url = new URL(request.url());
    const file = url.pathname.slice(1) || "index.html";
    if (url.origin !== origin || request.method() !== "GET" || request.postData() != null || file.includes("..")) {
      errors.push("Unexpected request " + file);
      return route.abort();
    }
    requests.push(file);
    if (pauseBuild && file === "toolchain/manifest.json") await pauseBuild();
    const asset = file.startsWith("toolchain/") ? path.join(sdk, file.slice("toolchain/".length)) : path.join(site, file);
    if (!fs.existsSync(asset)) return route.fulfill({ status: 404, body: "" });
    return route.fulfill({ path: asset });
  });
  const page = await context.newPage();
  page.setDefaultTimeout(15_000);
  page.on("pageerror", error => errors.push(error.message));
  const text = name => page.getByText(name, { exact: true }).first();
  const action = name => page.locator('[aria-label="' + name + '"]:visible').first();
  const guest = name => page.locator(".run-host").getByText(name, { exact: true });
  const shot = async name => {
    if (!screenshots) return;
    fs.mkdirSync(screenshots, { recursive: true });
    await page.mouse.move(0, 0);
    await page.screenshot({ path: path.join(screenshots, name + ".png"), animations: "disabled" });
  };
  const source = async expected => {
    await page.waitForFunction(value => document.querySelector('textarea[aria-label="Code"]')?.value === value, expected);
  };
  const modifier = process.platform === "darwin" ? "Meta" : "Control";

  try {
    await page.setViewportSize({ width: 390, height: 844 });
    await page.goto(origin);
    await action("Project Options").click();
    await text("Open…").waitFor();
    await shot("phone-open");
    const picker = page.waitForEvent("filechooser");
    await text("Open…").click();
    const chooser = await picker;
    // Leave room for Chromium's folder chooser. In a narrow headless
    // window even an unstyled webkitdirectory input can report cancel.
    await page.setViewportSize(desktop);
    await chooser.setFiles(folder);
    await source(files["Package.swift"]);
    await text("Botany").waitFor();
    assert.equal(await action("Run Product").count(), 0);
    const sidebar = page.locator('[data-vid^="sidebar-folder-"]').last();
    await sidebar.getByRole("button").first().focus();
    const key = async (key, row) => {
      await page.keyboard.press(key);
      await page.waitForFunction(value => document.activeElement?.textContent === value, row);
    };
    await key("ArrowDown", "▸Package.swift");
    await key("ArrowRight", "▾Package.swift");
    await key("ArrowDown", "▸Catalog");
    await key("ArrowRight", "▾Catalog");
    await key("ArrowDown", "From 1.0.0");
    await key("ArrowDown", "Checkout");
    await key("ArrowUp", "From 1.0.0");
    await key("ArrowUp", "▾Catalog");
    await key("ArrowLeft", "▸Catalog");
    await key("ArrowDown", "▸Sources");
    await key("ArrowRight", "▾Sources");
    await key("ArrowDown", "▸Botany");
    await key("ArrowDown", "▸Garden");
    await key("ArrowRight", "▾Garden");
    await key("ArrowDown", "GardenApp.swift");
    await page.keyboard.press("Enter");
    await source(files[entry]);
    await key("ArrowDown", "PlantCard.swift");
    await key("ArrowUp", "GardenApp.swift");
    await key("ArrowUp", "▾Garden");
    await key("ArrowUp", "▸Botany");
    await key("ArrowUp", "▾Sources");
    await key("ArrowLeft", "▸Sources");
    await key("ArrowUp", "▸Catalog");
    await key("ArrowRight", "▾Catalog");
    await sidebar.getByTestId("swift-file-Package.swift").click();
    await source(files["Package.swift"]);
    await action("Choose Product").click();
    await text("Garden").waitFor();
    await shot("products");
    await text("Shop").click();
    await action("Run Product").click();
    await page.getByText(/This target uses dependencies/).waitFor();
    await text("Done").click();
    await action("Choose Product").click();
    await text("Garden").click();
    await source(files["Package.swift"]);
    await shot("dependencies");
    await page.keyboard.press(modifier + "+Shift+o");
    // A paste followed by Return can happen before the next list render.
    // The empty query still has Package.swift first at this point.
    await page.getByPlaceholder("Find a file").evaluate(field => {
      field.focus();
      field.value = "GardenApp";
      field.dispatchEvent(new Event("input", { bubbles: true }));
      field.dispatchEvent(new KeyboardEvent("keydown", {
        key: "Enter", code: "Enter", bubbles: true, cancelable: true
      }));
    });
    await source(files[entry]);
    await page.keyboard.press(modifier + "+Shift+o");
    await page.getByPlaceholder("Find a file").fill("garden pc");
    await text(card).waitFor();
    await shot("quick-open");
    await page.keyboard.press("Enter");
    await source(files[card]);
    await text("Sources").click();
    await page.keyboard.press(modifier + "+Shift+j");
    await page.getByTestId("swift-file-" + card).waitFor();
    await page.reload();
    await source(files[card]);
    await text("Garden").waitFor();
    await page.getByTestId("swift-file-" + card).waitFor();
    await shot("restored");
    assert.deepEqual(requests.filter(file => file.startsWith("toolchain/") && file !== "toolchain/manifest.json"), []);
    assert(!requests.some(file => file.startsWith("prebuilt/")));

    // The source belongs to Garden. Keep the library selected for Run,
    // while the declaration uses a value from Garden's other Swift file.
    await action("Choose Product").click();
    await page.getByText("Botany", { exact: true }).last().click();
    await action("Build Product").waitFor();
    const morning = files[card].split("\n").findIndex(line => line.startsWith('#Preview("Morning")')) + 1;
    await page.waitForFunction(line => {
      const button = document.querySelector('[data-aligned] [data-testid="source-line-' + line + '"]');
      const area = document.querySelector("textarea");
      if (!button || !area) return false;
      const style = getComputedStyle(area), rect = button.getBoundingClientRect();
      const expected = area.getBoundingClientRect().top + area.clientTop + parseFloat(style.paddingTop)
        + parseFloat(style.lineHeight) * (line - 0.5) - area.scrollTop;
      return Math.abs(rect.top + rect.height / 2 - expected) < 1;
    }, morning);
    await action("Preview Morning at line " + morning).click();
    await guest("Lemon thyme").waitFor({ timeout: 90_000 });
    await action("Build Product").waitFor();
    await shot("preview-from-source");
    await text("Stop Preview").click();
    await action("Choose Product").click();
    await page.getByText("Garden", { exact: true }).last().click();
    await action("Run Product").waitFor();
    await text("Preview").click();
    await text("Evening").click();
    await guest("Evening mint").waitFor({ timeout: 90_000 });
    await source(files[card]);
    await shot("preview");
    await guest("Water now").click();
    await guest("Watered today").waitFor();
    await action("Run Product").click();
    await guest("Kitchen basil").waitFor({ timeout: 90_000 });
    await guest("Due today").waitFor();
    await shot("run");
    await action("Show Inspector").click();
    await text("View Hierarchy").waitFor();
    await shot("inspector");
    await action("Hide Inspector").click();
    await action("Stop").click();
    await source(files[card]);

    await page.setViewportSize({ width: 390, height: 844 });
    await action("Run Product").click();
    await guest("Kitchen basil").waitFor();
    await shot("phone-run");
    await action("Show Inspector").click();
    await text("Run Log").waitFor();
    await shot("phone-inspector");
    await text("Done").click();
    await action("Stop").click();
    await page.setViewportSize(desktop);

    // A second editor saves the companion file after worker startup
    // and before launch. A valid build of the earlier text must not run.
    const second = await context.newPage();
    await second.goto(origin);
    await second.getByTestId("swift-file-" + entry).click();
    const editor = second.getByLabel("Code", { exact: true });
    await second.waitForFunction(value => document.querySelector("textarea")?.value === value, files[entry]);
    await page.getByLabel("Code", { exact: true }).fill(files[card] + "\n// another build");
    let resume, entered;
    const paused = new Promise((resolve, reject) => {
      const timer = setTimeout(() => reject(Error("The worker did not start a target build")), 15_000);
      entered = () => { clearTimeout(timer); resolve(); };
    });
    pauseBuild = () => new Promise(resolve => { resume = resolve; entered(); });
    await action("Run Product").click();
    await paused;
    pauseBuild = undefined;
    try {
      await editor.fill(files[entry] + "\n// saved elsewhere");
      await second.getByTestId("swift-file-" + card).click();
      await second.waitForFunction(() => document.querySelector("textarea")?.value.includes("another build"));
      await second.close();
    } finally { resume(); }
    await page.getByText(/The file or selection changed/).waitFor({ timeout: 90_000 });
    assert.equal(await guest("Kitchen basil").count(), 0);
    assert.equal(fs.readFileSync(path.join(folder, entry), "utf8"), files[entry]);
    await text("Done").click();

    // A library builds explicitly, without launch. Check real diagnostics,
    // then verify both Swift's binary module and the relocatable Wasm object.
    await action("Choose Product").click();
    await page.getByText("Botany", { exact: true }).last().click();
    await action("Build Product").click();
    await page.getByText(/Sources\/Botany\/Plant\.swift:1:\d+: error/).first().waitFor({ timeout: 90_000 });
    await text("Done").click();
    await action("Open Quickly").click();
    await page.getByPlaceholder("Find a file").fill("Plant.swift");
    await text("Sources/Botany/Plant.swift").click();
    await source(files["Sources/Botany/Plant.swift"]);
    const plant = page.getByLabel("Code", { exact: true });
    await plant.fill("public func plantFamily() -> String { family }");
    await action("Build Product").click();
    await text("Built Botany for WASI").waitFor({ timeout: 90_000 });
    await shot("library");
    assert.equal(await action("Stop").count(), 0);
    const download = page.waitForEvent("download");
    await text("Download Library").click();
    const archive = await download;
    assert.equal(archive.suggestedFilename(), "Botany.zip");
    const data = fs.readFileSync(await archive.path()), headers = {};
    for (let i = 0; data.readUInt32LE(i) === 0x04034b50;) {
      const length = data.readUInt32LE(i + 18), end = i + 30 + data.readUInt16LE(i + 26);
      const payload = end + data.readUInt16LE(i + 28);
      headers[data.toString("utf8", i + 30, end)] = data.toString("hex", payload, payload + 4);
      i = payload + length;
    }
    assert.deepEqual(headers, { "Botany.o": "0061736d", "Botany.swiftmodule": "e29ca80e" });
    await plant.fill("public let plantFamily = 4");
    await text("Download Library").waitFor({ state: "hidden" });

    // Only explicit creation adopts a browser package. It starts in its
    // editable Swift file, without compiling or running anything on open.
    const builds = () => requests.filter(file => file === "toolchain/manifest.json").length;
    const previous = builds();
    await action("Project Options").click();
    await text("New Project…").click();
    await page.getByPlaceholder("Untitled").fill("Field notes");
    await text("Create").click();
    await page.getByTestId("swift-file-Sources/MyApp/App.swift").waitFor();
    await action("Run Product").waitFor();
    const code = page.getByLabel("Code", { exact: true });
    const starter = await code.inputValue();
    assert.match(starter, /#Preview\s*\{\s*ContentView\(\)\s*\}/);
    assert.equal(builds(), previous);
    await shot("new-package");
    await page.setViewportSize({ width: 390, height: 844 });
    const reveal = action("Show Project Files");
    await reveal.tap();
    await text("Project Files").waitFor();
    await page.getByTestId("swift-file-Sources/MyApp/App.swift").waitFor();
    await shot("phone-files");
    await page.getByTestId("swift-file-Package.swift").tap();
    await page.waitForFunction(() => document.querySelector("textarea")?.value.includes("import PackageDescription"));
    await reveal.tap();
    await text("Project Files").waitFor();
    const appFile = page.getByTestId("swift-file-Sources/MyApp/App.swift");
    if (!await appFile.count()) {
      await text("Sources").tap();
      await page.getByText("MyApp", { exact: true }).last().tap();
    }
    await appFile.tap();
    await source(starter);
    await page.setViewportSize(desktop);
    await text("Preview").click();
    await guest("Hello, world!").waitFor({ timeout: 90_000 });
    await shot("blank-preview");
    await text("Stop Preview").click();
    await guest("Hello, world!").waitFor({ state: "hidden" });
    await code.fill(starter.replace("Hello, world!", "Hello from Field notes"));
    await action("Run Product").click();
    await guest("Hello from Field notes").waitFor({ timeout: 90_000 });
    await action("Stop").click();

    await action("Project Options").click();
    await text("Open Examples").click();
    await action("Choose Product").click();
    await text("LivingRoom").waitFor();
    await page.getByText("2048", { exact: true }).last().click();
    await action("Open Quickly").click();
    await page.getByPlaceholder("Find a file").fill("Game2048.swift");
    await text("Sources/Game2048/Game2048.swift").click();
    await page.waitForFunction(() => document.querySelector("textarea")?.value.includes('title: "SCORE"'));
    const edited = (await code.inputValue()).replace('title: "SCORE"', 'title: "POINTS"');
    await code.fill(edited);
    await action("Run Product").click();
    await guest("POINTS").waitFor({ timeout: 90_000 });
    await shot("edited-2048");
    await action("Stop").click();
    await page.reload();
    await source(edited);
    assert.deepEqual(errors, []);
    console.log("Picker, keyboard, file search, library outputs, local multi-file Run, previews, mobile inspector, stale build and edited Examples passed.");
  } finally { await context.close(); }
}

async function main() {
  assert(fs.existsSync(path.join(sdk, "manifest.json")), "Provide a staged browser toolchain");
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "browser-product-"));
  const folder = path.join(root, "Greenhouse");
  const browser = await chromium.launch({ executablePath: process.env.CHROMIUM,
    args: ["--js-flags=--liftoff-only --no-wasm-tier-up --wasm-num-compilation-tasks=1"] });
  try {
    for (const [leaf, content] of Object.entries(files)) {
      fs.mkdirSync(path.dirname(path.join(folder, leaf)), { recursive: true });
      fs.writeFileSync(path.join(folder, leaf), content);
    }
    await check(browser, folder);
  } finally {
    await browser.close();
    fs.rmSync(root, { recursive: true, force: true });
  }
}
main().catch(error => { console.error(error); process.exitCode = 1; });
