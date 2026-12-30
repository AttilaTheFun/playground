// Open the actual link copied from the native editor in clean mobile contexts.
// No requests leave Chromium. Pass the staged Pages root and a clipboard file.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const {join, resolve} = require("node:path");
const {gunzipSync} = require("node:zlib");
const {chromium} = require("playwright-core");

const published = "https://attilathefun.github.io/shaker/";
const base = published + "play/";
const site = resolve(process.argv[2]);
const copied = fs.readFileSync(process.argv[3], "utf8").trim();
const olderSites = process.argv.slice(4).map(path => resolve(path));
const fixture = fs.readFileSync(join(__dirname, "Bonus.swift"), "utf8");
const pin = JSON.parse(fs.readFileSync(join(site, "play/ftls.json"), "utf8"));
const previous = "6593467c2f2bd7cdb60643c64027a991a9aa469c153aed1712759ea9dca7bfd5";
const assertSource = (link, text) => {
  assert.ok(link.startsWith(base + "#swift="));
  const payload = link.slice((base + "#swift=").length);
  assert.match(payload, /^[a-zA-Z0-9_-]+$/);
  assert.deepEqual(gunzipSync(Buffer.from(payload, "base64url")), Buffer.from(text));
};

async function open(browser, url, hash, root = site) {
  const page = await browser.newPage({
    viewport: {width:390, height:844}, isMobile:true, hasTouch:true,
  });
  page.setDefaultTimeout(10000);
  const errors = [];
  page.on("pageerror", e => errors.push(e.message));
  const assets = () => new Set(fs.readdirSync(join(root, "play")).map(name => "play/" + name));
  let allowed = assets();
  let fetched = 0;
  await page.route("**/*", async route => {
    const r = route.request(), url = r.url();
    const path = url === base ? "play/index.html" : url.slice(published.length);
    const wasm = "runtime/ftls/" + hash + "/ftls.wasm";
    if (!url.startsWith(published) || (!allowed.has(path) && path !== wasm) || r.method() !== "GET" ||
        r.headers().authorization || r.headers().cookie) {
      errors.push("Unexpected request to " + new URL(url).origin);
      return route.abort();
    }
    if (path === wasm) fetched++;
    if (path === "play/ftls.json" && hash === previous && root === site) {
      // Exercise an old compiler with the same player UI.
      return route.fulfill({json:{reactorSHA256:hash}});
    }
    return route.fulfill({path:join(root, path)});
  });
  await page.goto(url);
  await page.waitForSelector("#screen button, #error:visible");
  assert.equal(fetched, 1);
  assert.deepEqual(errors, []);
  return {page, async reloadAfterDeploy() {
    root = site;
    hash = pin.reactorSHA256;
    allowed = assets();
    await page.reload();
    await page.waitForSelector("#screen button");
    assert.equal(page.url(), url);
    assert.equal(fetched, 2);
    assert.equal(await page.inputValue("#code"), fixture);
    assert.ok(await page.isHidden("#error"));
  }, async finish() {
    await page.close();
    assert.deepEqual(errors, []);
  }};
}

async function tapScore(page, n) {
  await page.getByRole("button", {name:"Bonus", exact:true}).tap();
  await page.getByText("Score " + n, {exact:true}).waitFor();
}

async function main() {
  assertSource(copied, fixture);
  const browser = await chromium.launch({executablePath:process.env.CHROMIUM});
  try {
    const compatible = fixture.replace("score += 1; score += 2", "score += 5");
    assert.notEqual(compatible, fixture);
    for (const root of [site, ...olderSites]) {
      const {page, finish, reloadAfterDeploy} = await open(browser, copied, previous, root);
      const error = page.locator("#error");
      assert.ok(await error.isVisible());
      console.log("Previous compiler", root, await error.innerText());
      assert.match(await error.innerText(), /assignment|state|action|already|twice/i);
      if (root === site) assert.match(await error.innerText(), /Reload the page/);
      assert.equal(await page.inputValue("#code"), fixture);
      const image = root === site ? "older-compiler.png" : "older-player-" + olderSites.indexOf(root) + ".png";
      if (process.env.PROOF) await page.screenshot({path:join(process.env.PROOF, image)});
      await reloadAfterDeploy();
      await tapScore(page, 3);
      console.log("Same page after deployment and reload scored 3");
      await finish();

      const recovery = await open(browser, copied, previous, root);
      await recovery.page.tap("#remix");
      await recovery.page.fill("#code", fixture + "\n");
      await recovery.page.tap("#run");
      await recovery.page.waitForSelector("#error:visible");
      assert.doesNotMatch(await recovery.page.innerText("#error"), /Reload the page/);
      await recovery.page.fill("#code", compatible);
      await recovery.page.tap("#run");
      await tapScore(recovery.page, 5);
      await recovery.finish();
    }

    const {page: current, finish} = await open(browser, copied, pin.reactorSHA256);
    assert.equal(await current.inputValue("#code"), fixture);
    await tapScore(current, 3);
    await current.tap("#source");
    assert.ok(await current.locator("#code").evaluate(node => node.readOnly));
    await current.tap("#remix");
    await current.fill("#code", compatible);
    await current.tap("#run");
    await tapScore(current, 8);
    if (process.env.PROOF) await current.screenshot({path:join(process.env.PROOF, "remix.png")});
    await current.tap("#share");
    await current.waitForSelector("#sharing[open]");
    const remix = await current.inputValue("#link");
    assertSource(remix, compatible);
    await finish();
    for (const [link, first] of [[remix, 5], [copied, 3]]) {
      const fresh = await open(browser, link, pin.reactorSHA256);
      await tapScore(fresh.page, first);
      await fresh.finish();
    }
    console.log("Recovered on old compiler. New compiler scored 3 then 8. Fresh remix 5, original 3.");
  } finally {
    await browser.close();
  }
}
main().catch(error => { console.error(error); process.exitCode = 1; });
