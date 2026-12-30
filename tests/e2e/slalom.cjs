// Run against //Examples/Slalom:web_site. Serve only the staged app.
const { chromium } = require("playwright-core");
const assert = require("node:assert/strict");
const { join, resolve } = require("node:path");

async function play(browser, root, width, height) {
  const base = "https://shaker.test/Examples/Slalom/";
  const mobile = width < 500;
  const page = await browser.newPage({
    viewport: { width, height }, hasTouch: mobile, isMobile: mobile,
  });
  const errors = [];
  page.setDefaultTimeout(15000);
  page.on("pageerror", error => errors.push(error.message));
  await page.route("**/*", async route => {
    const url = new URL(route.request().url());
    if (!url.href.startsWith(base)) {
      errors.push(url.href);
      return route.abort();
    }
    const name = url.pathname.slice("/Examples/Slalom/".length) || "index.html";
    try {
      await route.fulfill({
        path: join(root, name),
        headers: {"Cross-Origin-Embedder-Policy":"require-corp", "Cross-Origin-Opener-Policy":"same-origin"},
      });
    } catch {
      errors.push(name);
      await route.fulfill({status: 404});
    }
  });
  const screenshot = async name => {
    if (process.env.PROOF) {
      await page.screenshot({path: join(process.env.PROOF, "slalom-" + width + "-" + name + ".png")});
    }
  };
  const score = n => page.getByText(new RegExp("^Gates\\s+" + n + "$")).first().waitFor();
  const press = name => {
    const button = page.getByText(name, {exact:true}).first();
    return mobile ? button.tap() : button.click();
  };
  try {
    await page.goto(base);
    await page.getByText("Start", {exact:true}).first().waitFor();
    await screenshot("start");
    await press("Start");
    await score(1);
    await screenshot("first");
    await page.getByText("Try again", {exact:true}).first().waitFor();
    await score(1);
    await press("Try again");
    await score(0);
    await score(1);

    // The second flag pair is 78 course units to the right of the first.
    const scale = Math.min(width / 360, height / 600);
    const y = height / 2, x = width / 2 + 78 * scale;
    if (mobile) {
      const cdp = await page.context().newCDPSession(page);
      await cdp.send("Input.dispatchTouchEvent", {type:"touchStart", touchPoints:[{x:width/2, y}]});
      await cdp.send("Input.dispatchTouchEvent", {type:"touchMove", touchPoints:[{x, y}]});
      await score(2);
      await cdp.send("Input.dispatchTouchEvent", {type:"touchEnd", touchPoints:[]});
    } else {
      await page.mouse.move(width / 2, y);
      await page.mouse.down();
      await page.mouse.move(x, y, {steps:4});
      await score(2);
      await page.mouse.up();
    }
    await screenshot("second");
    assert.deepEqual(errors, []);
    console.log(width, height, "missed the second gate, restarted and steered through it");
  } catch (error) {
    await screenshot("failure");
    console.error(await page.locator("body").innerText(), errors);
    throw error;
  } finally {
    await page.close();
  }
}

async function main() {
  const browser = await chromium.launch({executablePath:process.env.CHROMIUM});
  try {
    const root = resolve(process.argv[2]);
    await play(browser, root, 390, 844);
    await play(browser, root, 1080, 720);
  } finally {
    await browser.close();
  }
}
main().catch(error => { console.error(error); process.exitCode = 1; });
