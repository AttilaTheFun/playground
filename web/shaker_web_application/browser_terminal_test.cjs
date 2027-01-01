// Exercise a real Swift command in a fresh browser copy. Only the Swift
// compiler and static site files are served. No compilation endpoint.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { chromium } = require("playwright-core");
const [site, sdk = path.join(site, "toolchain"), screenshots] = process.argv.slice(2);
const origin = "https://shaker.invalid";
const root = fs.mkdtempSync(path.join(os.tmpdir(), "SwiftTools-"));
const target = "Read" + Date.now();
const product = "Count" + Date.now();
const files = {
  "Package.swift": '// swift-tools-version: 6.2\nimport PackageDescription\n' +
    'let package = Package(name: "FieldNotes", products: [\n' +
    '    .executable(name: "' + product + '", targets: ["' + target + '"]),\n' +
    '    .executable(name: "Badges", targets: ["Board"]),\n' +
    '    .executable(name: "Process", targets: ["Filter"])\n' +
    '], targets: [.executableTarget(name: "' + target + '"), .executableTarget(name: "Board"), .executableTarget(name: "Filter")])',
  ["Sources/" + target + "/main.swift"]: [
    'import Foundation',
    'print(CommandLine.arguments[0])',
    'print("Note? ", terminator: "")',
    'while let value = readLine() {',
    '    if value == "fail" { exit(7) }',
    '    if value == "long" { print(String(repeating: "x", count: 1_048_577)) }',
    '    if value == "loop" {',
    '        print("Busy now")',
    '        while true { }',
    '    }',
    '    print(describe(value))',
    '    FileHandle.standardError.write(Data("Recorded\\n".utf8))',
    '}',
    'print("No more notes")',
  ].join("\n"),
  ["Sources/" + target + "/Notes.swift"]: 'func describe(_ value: String) -> String { "\\(value.uppercased()) — \\(value.count)" }',
  "Sources/Filter/Filter.swift": [
    '@main struct FilterTool {',
    '    static func main() {',
    '        print("Ready to filter")',
    '        while let line = readLine() { print("Result: " + String(line.reversed())) }',
    '    }',
    '}',
  ].join("\n"),
  "Sources/Board/Board.swift": 'import SwiftUI\n@main struct BoardApp: App { var body: some Scene { WindowGroup { Text("Field notes board") } } }',
};

async function check(browser, fallback) {
  const page = await browser.newPage({ viewport: { width: 1120, height: 770 }, serviceWorkers: "block" });
  const failures = [];
  const commands = new Set();
  page.on("worker", worker => {
    if (!new URL(worker.url()).pathname.endsWith("/terminal_worker.js")) return;
    commands.add(worker);
    worker.on("close", () => commands.delete(worker));
  });
  const text = value => page.getByText(value, { exact: true }).first();
  const action = name => page.getByLabel(name, { exact: true }).first();
  const output = page.getByTestId("terminal-output");
  const input = page.getByPlaceholder("Standard input");
  const stop = page.getByTestId("terminal-close");
  const waitOutput = expected => page.waitForFunction(expected =>
    document.querySelector('[data-testid="terminal-output"]')?.textContent.includes(expected), expected);
  const shot = name => screenshots && page.screenshot({ path: path.join(screenshots, name + ".png") });
  const choose = async name => {
    await action("Choose Product").click();
    await page.getByText(name, { exact: true }).last().click();
  };
  const run = async () => {
    await action("Run Product").click();
    await stop.waitFor({ timeout: 90_000 });
  };
  const interrupt = async () => {
    assert.equal(commands.size, 1);
    const [worker] = commands;
    const closed = worker.waitForEvent("close", { timeout: 5000 });
    await stop.click();
    await closed;
    await stop.waitFor({ state: "hidden" });
    assert.equal(commands.size, 0);
  };
  const send = async value => {
    await text("Waiting for input").waitFor();
    await input.fill(value);
    await input.press("Enter");
  };
  page.setDefaultTimeout(10_000);
  page.on("pageerror", e => failures.push(e.message));
  if (fallback) await page.addInitScript(() => {
    Object.defineProperty(WebAssembly, "Suspending", { value: undefined });
    Object.defineProperty(WebAssembly, "promising", { value: undefined });
  });
  await page.route("**/*", route => {
    const request = route.request(), url = new URL(request.url());
    const file = url.pathname.slice(1) || "index.html";
    if (url.origin !== origin || request.method() !== "GET" || request.postData() != null || file.includes("..")) {
      failures.push("Unexpected request " + file);
      return route.abort();
    }
    const asset = file.startsWith("toolchain/") ? path.join(sdk, file.slice("toolchain/".length)) : path.join(site, file);
    return fs.existsSync(asset) ? route.fulfill({ path: asset }) : route.fulfill({ status: 404, body: "" });
  });
  try {
    await page.goto(origin);
    await action("Choose Product").waitFor();
    assert.equal(await page.evaluate(() => crossOriginIsolated), false);
    await action("Project Options").click();
    const picker = page.waitForEvent("filechooser");
    await text("Open…").click();
    await (await picker).setFiles(root);
    await text(product).waitFor();
    if (fallback) {
      await choose("Process");
      await run();
      await text("Input before launch").waitFor();
      await page.locator("textarea:visible").last().fill("alpha\nbeta");
      await shot("terminal-fallback");
      await text("Start Command").click();
      await text("Exited with code 0").waitFor();
      await waitOutput("Result: ahpla");
      await waitOutput("Result: ateb");
      await stop.click();
    } else {
      await run();
      await waitOutput(product);
      await waitOutput("Note?");
      await send("café 🌿");
      await waitOutput("CAFÉ 🌿 — 6");
      await waitOutput("stderr › Recorded");
      await text("Waiting for input").waitFor();
      await shot("terminal");
      await send("oak");
      await waitOutput("OAK — 3");
      await text("EOF").click();
      await text("Exited with code 0").waitFor();
      await waitOutput("No more notes");
      await stop.click();

      await run();
      await text("Waiting for input").waitFor();
      assert(!(await output.textContent()).includes("OAK"));
      await interrupt();

      await run();
      await send("loop");
      await waitOutput("Busy now");
      await interrupt();

      await run();
      await send("fail");
      await text("Exited with code 7").waitFor();
      await stop.click();

      await run();
      await send("long");
      await text("Stopped at the terminal output limit.").waitFor();
      await stop.click();

      await choose("Process");
      await run();
      await send("east");
      await waitOutput("Result: tsae");
      assert(!(await output.textContent()).includes("Busy now"));
      await stop.click();

      await choose("Badges");
      await action("Run Product").click();
      await page.locator(".run-host").getByText("Field notes board").waitFor({ timeout: 90_000 });
      await action("Stop").click();
      assert.equal(await stop.count(), 0);
    }
    assert.deepEqual(failures, []);
    console.log(fallback ? "Pre-supplied input and EOF passed." : "Swift stdin, stdout, stderr, EOF, exit codes, output limit, blocked/spinning Stop, fresh sessions and SwiftUI passed.");
  } catch (error) {
    console.error(failures, (await page.locator("body").innerText()).slice(-1400));
    await shot("terminal-failure");
    throw error;
  } finally { await page.close(); }
}

async function main() {
  const browser = await chromium.launch({ executablePath: process.env.CHROMIUM });
  try {
    if (screenshots) fs.mkdirSync(screenshots, { recursive: true });
    for (const [file, text] of Object.entries(files)) {
      fs.mkdirSync(path.dirname(path.join(root, file)), { recursive: true });
      fs.writeFileSync(path.join(root, file), text);
    }
    await check(browser, false);
    await check(browser, true);
    for (const [file, source] of Object.entries(files)) assert.equal(fs.readFileSync(path.join(root, file), "utf8"), source);
  } finally {
    await browser.close();
    fs.rmSync(root, { recursive: true, force: true });
  }
}
main().catch(error => { console.error(error); process.exitCode = 1; });
