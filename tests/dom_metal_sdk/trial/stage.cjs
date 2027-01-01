/** Prepare a private site with opt-in Run and Preview support. Never modify a build or checked-out source. */
const assert = require("node:assert/strict")
const fs = require("node:fs")
const { createHash } = require("node:crypto")
const { gzipSync, gunzipSync } = require("node:zlib")
const { join, resolve } = require("node:path")

const [site, toolchain, sdk, runtime, out] = process.argv.slice(2)
assert(out, "Pass editor site, browser toolchain, SDK, runtime and a fresh output directory")
for (const input of [site, toolchain, sdk, runtime]) {
  assert(!resolve(out).startsWith(resolve(input) + "/"), "Output must be outside all inputs")
}
fs.mkdirSync(out)
fs.cpSync(site, out, {
  recursive: true, dereference: true,
  filter: path => resolve(path) !== resolve(site, "toolchain"),
})
fs.cpSync(toolchain, join(out, "toolchain"), { recursive: true, dereference: true })
const trial = join(out, "metal")
fs.mkdirSync(trial)
const json = (dir, name) => JSON.parse(fs.readFileSync(join(dir, name)))
const digest = bytes => createHash("sha256").update(bytes).digest("hex")

// Compare bytes, including across filenames. Ordinals in archive names change
// with the SDK graph. Store each missing file once in one compressed response.
const base = json(toolchain, "manifest.json")
const full = json(sdk, "manifest.json")
const gzip = join(toolchain, base.bundle + ".gz")
const blob = fs.existsSync(gzip) ? gunzipSync(fs.readFileSync(gzip)) : fs.readFileSync(join(toolchain, base.bundle))
const known = new Map()
for (const item of base.files) {
  const data = blob.subarray(item.offset, item.offset + item.size)
  assert.equal(data.length, item.size)
  known.set(digest(data), { base: item.path })
}
const files = [], parts = []
let offset = 0, total = 0
for (const name of fs.readdirSync(sdk, { recursive: true }).sort()) {
  if (!fs.statSync(join(sdk, name)).isFile()) continue
  const data = fs.readFileSync(join(sdk, name)), hash = digest(data)
  if (!known.has(hash)) {
    parts.push(data)
    known.set(hash, { offset, size: data.length })
    offset += data.length
  }
  total += data.length
  files.push({ path: "sdk/" + name, ...known.get(hash) })
}
const delta = Buffer.concat(parts), zipped = gzipSync(delta)
const overlay = {
  version: String(base.version), digest: digest(delta), bytes: delta.length, files,
  sdk: {
    archives: full.archives.map(name => "sdk/" + name),
    exports: full.exports,
    clangModules: full.clang_modules.map(item => ({
      name: item.name, modulemap: "sdk/" + item.modulemap, include: "sdk/" + item.include,
    })),
  },
}
fs.writeFileSync(join(trial, "sdk.json"), JSON.stringify(overlay))
fs.writeFileSync(join(trial, "sdk.gz"), zipped)
console.log("Full SDK %d bytes, reused %d, added %d (%d gzip)", total, total - offset, offset, zipped.length)

// Reuse every matching editor JS module, including the stamped URLs loaded
// by the editor itself. Only the generated Swift FFI bridge is guest-specific.
const stamp = fs.readFileSync(join(out, "index.html"), "utf8").match(/runtime\/boot\.js(\?v=[\w-]+)/)?.[1] ?? ""
const modules = []
for (const name of fs.readdirSync(runtime, { recursive: true })) {
  if (!name.endsWith(".js")) continue
  const source = fs.readFileSync(join(runtime, name), "utf8")
  const bridge = name === "app_bridge.js"
  if (bridge) fs.copyFileSync(join(runtime, name), join(trial, name))
  const actual = bridge ? source : fs.readFileSync(join(out, name), "utf8")
  assert(actual.replace(/\?v=[\w-]+(?=")/g, "") === source, "Mismatched Isomer runtime " + name)
  const hash = digest(Buffer.from(actual))
  modules.push({ name, url: bridge ? name + "?v=" + hash : "../" + name + stamp, hash })
}
fs.writeFileSync(join(trial, "runtime.json"), JSON.stringify(modules))
const host = join(__dirname, "../../../web/shaker_web_application/metal")
for (const name of ["compiler.js", "renderer.js", "frame.html"]) fs.copyFileSync(join(host, name), join(trial, name))
