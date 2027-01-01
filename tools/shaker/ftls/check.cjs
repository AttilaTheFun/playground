// A private static site with no compilation service. Pass --stock-counter
// with a complete toolchain and no prebuilt template to test both compilers.
const { chromium } = require("playwright-core");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const http = require("node:http");

async function check() {
  const root = fs.realpathSync(process.argv[2]);
  const requests = [];
  const errors = [];
  const types = { ".js": "text/javascript", ".html": "text/html", ".wasm": "application/wasm" };
  const server = http.createServer((req, res) => {
    const name = new URL(req.url, "http://localhost/").pathname.slice(1) || "index.html";
    requests.push(name);
    const file = path.resolve(root, name);
    if (req.method !== "GET" || !file.startsWith(root + path.sep) ||
        !fs.existsSync(file) || !fs.statSync(file).isFile() ||
        !fs.realpathSync(file).startsWith(root + path.sep)) {
      res.writeHead(404);
      return res.end();
    }
    res.setHeader("Content-Type", types[path.extname(name)] || "application/octet-stream");
    fs.createReadStream(file).pipe(res);
  });
  const browser = await chromium.launch({ executablePath: process.env.CHROMIUM });
  try {
    await new Promise(resolve => server.listen(0, "127.0.0.1", resolve));
    const base = "http://127.0.0.1:" + server.address().port + "/";
    const page = await browser.newPage({ viewport: { width: 680, height: 760 } });
    page.on("pageerror", error => errors.push(String(error)));
    page.setDefaultTimeout(15000);
    await page.goto(base + "?compiler=ftls");
    await page.waitForFunction(() => !!window.__shakerHost);
    // This one-file compiler probe stays local to the test. The app serves Examples.zip.
    const source = fs.readFileSync(path.join(__dirname, "../../../tests/fixtures/swiftui/TapState.swift"), "utf8");
    const compile = text => page.evaluate(text => window.__shakerHost.compile(text), text);
    const run = (id = "counter") => page.evaluate(id => window.__shakerHost.run(id), id);
    const expectLabel = label => page.waitForFunction(
      text => window.__shakerHost.uiTree().includes(text), label);
    const tap = () => page.evaluate(() => window.__shakerHost.tap("Tap me"));

    // Even an opted-in page waits for a compile before loading the adapter.
    assert.deepEqual(requests.filter(name => name.startsWith("ftls/")), []);
    assert.equal(await compile(source), "");
    assert(requests.includes("ftls/ftls.wasm"));
    assert(!requests.includes("ftls/host.wasm"));
    await run();
    await expectLabel("Tapped 0 times");
    await page.getByText("Tap me", { exact: true }).click();
    await expectLabel("Tapped 1 times");
    await page.evaluate(async () => {
      for (let i = 0; i < 9; ++i) await window.__shakerHost.tap("Tap me");
    });
    await expectLabel("Tapped 10 times");

    assert.equal(await compile(source.replace("Tapped ", "Total ").replace("+= 1", "+= 3")), "");
    await run();
    await expectLabel("Total 10 times");
    await tap();
    await expectLabel("Total 13 times");
    assert.match(await compile(source.replace("+= 1", "+= missing")), /error:/);
    await tap();
    await expectLabel("Total 16 times");
    assert.equal(await compile(source), "");
    await run();
    await expectLabel("Tapped 16 times");

    // Change exactly one part of the state identity at a time.
    const renamed = source.replaceAll(/\bcount\b/g, "score");
    const other = renamed.replaceAll("TapState", "OtherScreen");
    for (const [text, project] of [[renamed, "counter"], [other, "counter"], [other, "another"]]) {
      assert.equal(await compile(text), "");
      await run(project);
      await expectLabel("Tapped 0 times");
      await tap();
      await expectLabel("Tapped 1 times");
    }
    // Older replies must never replace the newest successful edit.
    const [older, newer] = await Promise.all([
      compile(source.replace("Tapped ", "Old ")), compile(source.replace("Tapped ", "New ")),
    ]);
    assert.equal(older, "Superseded by a newer edit");
    assert.equal(newer, "");
    await run();
    await expectLabel("New 0 times");
    await page.evaluate(() => window.__shakerHost.stop());
    assert.deepEqual(requests.filter(name => /^(compiler_worker\.js|toolchain\/|compile$|prebuilt\/)/.test(name)), []);
    assert.equal(requests.filter(name => name === "ftls/ftls.wasm").length, 1);
    assert.equal(requests.filter(name => name === "ftls/host.wasm").length, 1);
    assert.deepEqual(errors, []);
    const ftlsFiles = new Set(requests.filter(name => name.startsWith("ftls/")));
    await page.close();

    // Simulate an ordinary deployment with no staged assets.
    requests.length = 0;
    const unstaged = await browser.newPage();
    const missing = [];
    await unstaged.route("**/ftls/**", route => {
      missing.push(new URL(route.request().url()).pathname);
      return route.fulfill({ status: 404 });
    });
    await unstaged.goto(base + "?compiler=ftls");
    await unstaged.waitForFunction(() => !!window.__shakerHost);
    const message = await unstaged.evaluate(text => window.__shakerHost.compile(text), source);
    assert.match(message, /no working FTLS bundle/);
    assert.match(message, /Remove \?compiler=ftls/);
    assert.deepEqual(missing, ["/ftls/shaker.js"]);
    assert.deepEqual(requests.filter(name => /^(compiler_worker\.js|toolchain\/|compile$)/.test(name)), []);

    // Follow the diagnostic in the same tab. Only this reload selects stock.
    await unstaged.goto(base);
    await unstaged.waitForFunction(() => !!window.__shakerHost &&
      !window.__shakerHost.toolchainStatus().includes("probing"));
    assert(requests.includes("compiler_worker.js"));
    assert.deepEqual(missing, ["/ftls/shaker.js"]);
    await unstaged.close();

    // No opt-in means the stock worker probes its usual toolchain.
    requests.length = 0;
    const stock = await browser.newPage();
    await stock.goto(base);
    await stock.waitForFunction(() => !!window.__shakerHost &&
      !window.__shakerHost.toolchainStatus().includes("probing"));
    assert(requests.includes("compiler_worker.js"));
    if (process.argv.includes("--stock-counter")) {
      assert.match(await stock.evaluate(() => window.__shakerHost.toolchainStatus()), /In-browser/);
      assert.equal(await stock.evaluate(text => window.__shakerHost.compile(text), source), "");
      await stock.evaluate(() => window.__shakerHost.run("counter"));
      await stock.waitForFunction(() => window.__shakerHost.uiTree().includes("Tapped 0 times"));
      await stock.getByText("Tap me", { exact: true }).click();
      await stock.waitForFunction(() => window.__shakerHost.uiTree().includes("Tapped 1 times"));
      assert(requests.some(name => name.startsWith("toolchain/swift-frontend.wasm")));
      assert(requests.some(name => name.startsWith("toolchain/wasm-ld.wasm")));
      const stockFiles = new Set(requests.filter(name =>
        /^(compiler_worker\.js$|toolchain_driver\.js$|toolchain\/)/.test(name)));
      function compressed(files) {
        let total = 0;
        for (const name of files) {
          const file = path.resolve(root, name);
          if (!file.startsWith(root + path.sep) || !fs.existsSync(file) ||
              !fs.realpathSync(file).startsWith(root + path.sep)) continue;
          total += name.endsWith(".gz") ? fs.statSync(file).size :
            require("node:child_process").execFileSync("gzip", ["-6", "-n", "-c", file],
              {maxBuffer:128 * 1024 * 1024}).length;
        }
        return total;
      }
      console.log("Unique compiler assets, gzip bytes", {stock:compressed(stockFiles), ftls:compressed(ftlsFiles)});
    }
    assert.equal(requests.some(name => name.startsWith("ftls/")), false);
    console.log("TapState, rapid taps, live edits, recovery, identity and compiler selection passed.");
  } finally {
    server.close();
    await browser.close();
  }
}

check().catch(error => { console.error(error); process.exitCode = 1; });
