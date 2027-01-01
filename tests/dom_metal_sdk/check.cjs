// Real browser rendering with a local route for every file, no web server.
const { chromium } = require("playwright-core")
const { join } = require("node:path")
const { readFileSync } = require("node:fs")
const assert = require("node:assert/strict")

async function check(site, wasm, evidence) {
  assert(site && wasm && evidence, "Pass the runtime, compiled fixture, and output directory")
  const module = await WebAssembly.compile(readFileSync(wasm))
  const exports = WebAssembly.Module.exports(module).map(item => item.name)
  for (const symbol of ["_initialize", "swift_ffi_isoStart", "swift_ffi_isoMetalViewFrame", "swift_ffi_isoMetalViewUnmount"]) {
    assert(exports.includes(symbol), "Missing host entry " + symbol)
  }
  assert(!exports.some(name => name.startsWith("iso_hot_")))
  console.log("Full reactor exports", exports.length)
  const browser = await chromium.launch({
    executablePath: process.env.CHROMIUM,
    args: ["--enable-unsafe-webgpu", "--enable-features=Vulkan", "--use-angle=swiftshader", "--use-vulkan=swiftshader"],
  })
  try {
    const page = await browser.newPage({ serviceWorkers: "block", viewport: { width: 720, height: 480 } })
    const issues = []
    const origin = "https://swatches.test"
    page.on("pageerror", error => { console.error(error); issues.push(error.message) })
    page.on("console", message => {
      if (message.type() === "error") issues.push(message.text())
      if (message.type() !== "debug") console.log(message.type(), message.text().slice(0, 400))
    })
    await page.route("**/*", route => {
      const url = new URL(route.request().url())
      const match = /^\/(index\.html|app\.wasm|(?:runtime\/)?[\w.-]+\.js)$/.exec(url.pathname)
      if (!match || url.origin !== origin || url.search) {
        issues.push(url.href)
        return route.abort()
      }
      const file = match[1]
      return route.fulfill({
        path: file === "app.wasm" ? wasm : join(site, file),
        contentType: file === "app.wasm" ? "application/wasm" : file === "index.html" ? "text/html" : "text/javascript",
      })
    })
    await page.goto(origin + "/index.html")
    await page.getByText("Lagoon", { exact: true }).waitFor({ timeout: 15000 })
    const canvas = page.locator("canvas:visible")
    await canvas.waitFor({ timeout: 10000 })
    // Verify the composited pixels, not just the presence of a canvas.
    async function capture(label, matches, filename = label) {
      await page.getByText(label, { exact: true }).waitFor({ timeout: 5000 })
      let pixel
      for (let attempt = 0; attempt < 25; attempt++) {
        const png = await canvas.screenshot({ timeout: 5000 })
        pixel = await page.evaluate(async bytes => {
          const image = await createImageBitmap(new Blob([Uint8Array.from(bytes)], { type: "image/png" }))
          const ctx = document.createElement("canvas").getContext("2d")
          ctx.drawImage(image, 0, 0, 1, 1)
          return [...ctx.getImageData(0, 0, 1, 1).data]
        }, [...png])
        if (matches(...pixel)) {
          await page.screenshot({ path: join(evidence, filename + ".png") })
          console.log(filename, pixel)
          return
        }
        await page.waitForTimeout(100)
      }
      assert.fail("Expected " + label + " on the Metal surface, got " + pixel)
    }
    const lagoon = (r, g, b) => g > r + 80 && b > r + 80
    const coral = (r, g, b) => r > g + 80 && r > b + 80
    await capture("Lagoon", lagoon)
    await page.getByRole("button", { name: "Change color" }).click({ timeout: 5000 })
    await capture("Coral", coral)
    for (const cycle of [1, 2]) {
      await page.getByRole("button", { name: "Hide surface" }).click({ timeout: 5000 })
      await canvas.waitFor({ state: "hidden", timeout: 5000 })
      await page.getByRole("button", { name: "Show surface" }).click({ timeout: 5000 })
      await capture("Coral", coral, "Remounted-" + cycle)
    }
    await page.getByRole("button", { name: "Change color" }).click({ timeout: 5000 })
    await capture("Lagoon", lagoon, "After-remount")
    assert.deepEqual(issues, [])
  } finally {
    await browser.close()
  }
}

check(...process.argv.slice(2)).catch(error => {
  console.error(error)
  process.exitCode = 1
})
