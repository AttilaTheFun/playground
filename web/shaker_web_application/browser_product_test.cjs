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

#Preview("Morning") { PlantCard(name: "Lemon thyme") }
#Preview("Evening") { PlantCard(name: name) }
`,
  "Sources/Botany/Plant.swift": "#error(\"Unrelated product\")",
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
    await text("▸").click();
    await text("Catalog").click();
    await text("Checkout").waitFor();
    await text("From 1.0.0").waitFor();
    await action("Choose Product").click();
    await text("Garden").waitFor();
    await shot("products");
    await text("Shop").click();
    await action("Run Product").click();
    await page.getByText(/This target needs dependencies/).waitFor();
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
    assert(starter.includes("#Preview { RootView() }"));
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
    await guest("Hello, Isomer").waitFor({ timeout: 90_000 });
    await shot("blank-preview");
    await text("Stop Preview").click();
    await guest("Hello, Isomer").waitFor({ state: "hidden" });
    await code.fill(starter.replace("Hello, Isomer", "Hello from Field notes"));
    await action("Run Product").click();
    await guest("Hello from Field notes").waitFor({ timeout: 90_000 });
    await action("Stop").click();

    // The existing Counter and its App.swift editor keep their identity.
    // Choosing a preview never launches the app, and Run masks its macros.
    await text("Counter").click();
    await text("Edit source").click();
    const edited = await code.inputValue() +
      '\n#Preview("Left") { Text("Unused sample") }\n#Preview("Right") { Text("Selected sample") }\n';
    assert(edited.includes("struct CounterApp"));
    await code.fill(edited);
    await text("Save").click();
    await code.waitFor({ state: "hidden" });
    await text("Preview").click();
    await text("Right").click();
    await guest("Selected sample").waitFor({ timeout: 90_000 });
    assert.equal(await guest("Tap me").count(), 0);
    await shot("saved-preview");
    await text("Run project").click();
    await guest("Tap me").waitFor({ timeout: 90_000 });
    await guest("Tap me").click();
    await guest("Tapped 1 times").waitFor();
    await action("Stop").click();
    await page.reload();
    await text("Edit source").click();
    await source(edited);
    assert.deepEqual(errors, []);
    console.log("Picker, file search, local multi-file Run, previews, mobile inspector, stale build and templates passed.");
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
