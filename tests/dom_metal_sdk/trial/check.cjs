// Exercise the staged editor UI with independent products and a sibling library.
const assert = require("node:assert/strict")
const fs = require("node:fs")
const { join } = require("node:path")
const { chromium } = require("playwright-core")

function fixture(work) {
  const folder = fs.mkdtempSync(join(work, "Swatches-"))
  const source = fs.readFileSync(join(__dirname, "..", "Fixture.swift"), "utf8")
  const files = {
    "Package.swift": '// swift-tools-version: 6.0\nimport PackageDescription\n' +
      'let package = Package(name: "Swatches", products: [' +
      '.executable(name: "Drawing", targets: ["Drawing"]), .executable(name: "Other", targets: ["Other"])],' +
      ' targets: [.target(name: "Paint"), .executableTarget(name: "Drawing", dependencies: ["Paint"]),' +
      ' .executableTarget(name: "Other")])',
    "Sources/Paint/Surface.swift": source.replace(/@main[\s\S]*?private struct Surface: View \{/,
        "public struct Surface: View {\n    public init() {}").replace("var body:", "public var body:"),
    "Sources/Drawing/App.swift": 'import SwiftUI\nimport Paint\n@main struct Drawing: App {\n' +
      '  var body: some Scene { WindowGroup { Surface() } }\n}\n#Preview { Surface() }\n',
    "Sources/Other/Other.swift": 'import SwiftUI\n@main struct Other: App {\n' +
      '  var body: some Scene { WindowGroup { Text("Ordinary SwiftUI") } }\n}\n',
  }
  for (const [name, value] of Object.entries(files)) {
    const file = join(folder, name)
    fs.mkdirSync(join(file, ".."), { recursive: true })
    fs.writeFileSync(file, value)
  }
  return folder
}

async function main(site, work, example) {
  const origin = "https://studio.test"
  const browser = await chromium.launch({ executablePath: process.env.CHROMIUM,
    args: ["--enable-unsafe-webgpu", "--enable-features=Vulkan", "--use-angle=swiftshader", "--use-vulkan=swiftshader"] })
  const page = await browser.newPage({ viewport: { width: 1360, height: 900 } })
  await page.addInitScript(() => { delete Element.prototype.moveBefore })
  const errors = [], loads = []
  page.setDefaultTimeout(12000)
  page.on("pageerror", e => { errors.push(e.message); console.error(e.message.slice(0, 240)) })
  page.on("console", m => { if (m.type() === "error") console.error(m.text().slice(0, 240)) })
  await page.route("**/*", route => {
    const request = route.request(), url = new URL(request.url())
    const file = url.pathname.slice(1) || "index.html"
    if (url.origin !== origin || request.method() !== "GET" || request.postData() || file.includes("..")) {
      errors.push("Unexpected request " + file)
      return route.abort()
    }
    if (file.startsWith("metal/")) { console.log("Trial requested", file); loads.push(file) }
    const path = join(site, file)
    return fs.existsSync(path) ? route.fulfill({ path }) : route.fulfill({ status: 404, body: "" })
  })
  const action = name => page.getByLabel(name, { exact: true }).first()
  const text = name => page.getByText(name, { exact: true }).first()
  const choose = async name => {
    await action("Choose Product").click()
    await page.getByText(name, { exact: true }).last().click()
  }
  const frameSelector = ".run-host iframe"
  async function previewSource(name) {
    await action("Open Quickly").click()
    await page.getByPlaceholder("Find a file").fill("App.swift")
    await text("Sources/" + name + "/App.swift").click()
    await text("Preview").click()
  }
  async function scene(name) {
    assert(["LivingRoom", "PocketWatch", "FallingVase"].includes(name))
    const other = name === "PocketWatch" ? "LivingRoom" : "PocketWatch"
    for (const operation of ["Run", "Preview"]) {
      const run = operation === "Run"
      await choose(run ? name : other)
      if (run) await action("Run Product").click()
      else await previewSource(name)
      const frame = page.frameLocator(frameSelector)
      const canvas = frame.locator("canvas:visible")
      await canvas.waitFor({ timeout: 70000 })
      const button = label => frame.getByRole("button", { name: label, exact: true })
      if (name === "PocketWatch") await button("Pause").click()
      await page.waitForTimeout(1500)
      const before = await canvas.screenshot()
      const prefix = join(work, name + "-" + operation)
      await page.screenshot({ path: prefix + ".png" })
      if (name === "LivingRoom") {
        const slider = frame.getByRole("slider").first()
        const rect = await slider.boundingBox()
        await slider.click({ position: { x: rect.width * 0.84, y: rect.height / 2 } })
      } else {
        await button("Play").click()
        await button("Pause").waitFor()
      }
      await page.waitForTimeout(name === "FallingVase" ? 3200 : 1200)
      assert(!before.equals(await canvas.screenshot()), "The control should change the visible frame")
      await page.screenshot({ path: prefix + "-active.png" })
      await button("Reset").click()
      if (run) await action("Stop").click()
      else await text("Stop Preview").click()
      await page.locator(frameSelector).waitFor({ state: "detached" })
      if (!run) await text(other).waitFor()
      assert.deepEqual(errors, [])
      console.log(name, operation, "passed interaction, reset and stop")
    }
  }
  async function interact(name) {
    const frame = page.frameLocator(frameSelector)
    await frame.getByText("Lagoon").waitFor({ timeout: 45000 })
    assert(await page.locator(frameSelector).evaluate(el => el.contentDocument === null))
    await frame.getByRole("button", { name: "Change color" }).click()
    await frame.getByText("Coral").waitFor()
    const canvas = frame.locator("canvas:visible")
    await canvas.waitFor()
    let pixel
    for (let i = 0; i < 15; i++) {
      const bytes = await canvas.screenshot()
      pixel = await page.evaluate(async data => {
        const image = await createImageBitmap(new Blob([Uint8Array.from(data)], { type: "image/png" }))
        const ctx = document.createElement("canvas").getContext("2d")
        ctx.drawImage(image, 0, 0, 1, 1)
        return [...ctx.getImageData(0, 0, 1, 1).data]
      }, [...bytes])
      if (pixel[0] > pixel[1] + 80 && pixel[0] > pixel[2] + 80) break
      await page.waitForTimeout(100)
    }
    console.log(name, pixel)
    assert(pixel[0] > pixel[1] + 80 && pixel[0] > pixel[2] + 80)
    await page.screenshot({ path: join(work, name + ".png") })
  }
  try {
    await page.goto(origin)
    await action("Choose Product").waitFor()
    assert.deepEqual(loads, [])
    await page.goto(origin + "/?metal=1")
    await action("Choose Product").waitFor()
    if (example) return await scene(example)
    await text("Examples").click()
    await action("Project Options").click()
    const picker = page.waitForEvent("filechooser")
    await text("Open…").click()
    await (await picker).setFiles(fixture(work))
    await text("Drawing").waitFor()
    await choose("Other")
    await action("Run Product").click()
    await page.locator(".run-host").getByText("Ordinary SwiftUI").waitFor({ timeout: 40000 })
    assert(!loads.includes("metal/sdk.gz"))
    console.log("Sibling product used the slim SDK")
    await action("Stop").click()
    await choose("Drawing")
    await action("Run Product").click()
    await interact("Product")
    await action("Stop").click()
    await page.locator('iframe[title="Metal preview"]').waitFor({ state: "detached" })
    await choose("Other")
    await previewSource("Drawing")
    await interact("Preview")
    const code = action("Code")
    const original = await code.inputValue()
    await code.fill(original.replace("#Preview { Surface() }", "#Preview { UnknownSwatch() }"))
    await text("Last successful preview").waitFor()
    await text("Refresh Preview").click()
    await text("Build failed").waitFor({ timeout: 45000 })
    await page.getByText(/cannot find .*UnknownSwatch/).first().waitFor()
    await page.screenshot({ path: join(work, "Diagnostic.png") })
    const frame = page.frameLocator(frameSelector)
    await frame.getByText("Coral").waitFor()
    const stop = await text("Stop Preview").boundingBox()
    const refresh = await text("Refresh Preview").boundingBox()
    assert(stop.x + stop.width <= refresh.x, "The preview actions must not overlap.")
    await text("Done").click()
    await frame.getByRole("button", { name: "Change color" }).click()
    await frame.getByText("Lagoon").waitFor()
    await code.fill(original.replace("#Preview { Surface() }", '#Preview { Text("Corrected") }'))
    await text("Refresh Preview").click()
    await frame.getByText("Corrected").waitFor({ timeout: 45000 })
    await text("Last successful preview").waitFor({ state: "hidden" })
    console.log("The bad edit kept the active guest. Refresh installed the corrected declaration.")
    await action("Open Quickly").click()
    await page.getByPlaceholder("Find a file").waitFor()
    await page.locator(frameSelector).waitFor({ state: "detached" })
    await page.getByPlaceholder("Find a file").fill("Surface.swift")
    await text("Sources/Paint/Surface.swift").waitFor()
    await page.screenshot({ path: join(work, "Sheet.png") })
    await text("Cancel").click()
    await frame.getByText("Corrected").waitFor()
    await text("Stop Preview").click()
    await page.locator('iframe[title="Metal preview"]').waitFor({ state: "detached" })
    await action("Open Quickly").click()
    await text("Cancel").click()
    await page.waitForTimeout(300)
    assert.equal(await page.locator('iframe[title="Metal preview"]').count(), 0)
    await text("Other").waitFor()
    assert.deepEqual(errors, [])
    console.log("The preview kept the selected product. Both isolated frames stopped.")
  } catch (error) {
    await page.screenshot({ path: join(work, "failure.png") })
    console.error((await page.locator("body").innerText()).slice(-1200))
    throw error
  } finally { await browser.close() }
}
main(...process.argv.slice(2)).catch(error => { console.error(error); process.exitCode = 1 })
