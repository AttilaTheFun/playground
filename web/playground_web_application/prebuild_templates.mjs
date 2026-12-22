// The templates built ahead, for the site (tools/playground/package_site.sh):
// each template's source compiled with the site's own in-browser toolchain
// and the page's own driver (toolchain_driver.js), under Node, so what it
// writes is what the page would build. The page's worker serves a project
// whose source is one of these from prebuilt/ before it loads the
// compiler: opening an unedited template needs no build in the browser
// (playground#117: a cold build on a 4 GB iPhone was more than Safari
// allows a page).
//
// An exception to the rule that new tooling is Swift: this runs the page's
// own compiler driver (toolchain_driver.js, a JS module) under Node, exactly
// as the browser does, so its output is the page's own. A Swift wrapper
// around it would only add a layer.
//
//   node prebuild_templates.mjs --toolchain <dir> --driver <toolchain_driver.js> \
//       --assets <dir of template .swift files> --out <site's playground/prebuilt>
//
// --toolchain: the site's playground/toolchain (manifest.json, bundle.bin.gz,
// the gzipped frontend and linker, in parts or whole). Writes
// <out>/<manifest version>/<SHA-256 of the source>.wasm.gz for each template,
// the folder named for the toolchain, so a site's prebuilt builds are only
// ever its own toolchain's, and that folder's index.json: each template's
// asset, SHA-256 and file, which the worker matches a source against before
// it asks for any build (no other source's digest ever leaves the browser),
// and each build's length and SHA-256, which it checks the build against:
// the SHA-256 only where the page has Web Crypto (a secure origin, as Pages
// is). On an insecure origin only the length is checked, so a same-length
// change there would go unseen.
// Fails if any template doesn't build.
import { createHash } from "node:crypto";
import fs from "node:fs";
import path from "node:path";
import zlib from "node:zlib";

const options = {};
for (let i = 2; i < process.argv.length; i += 2) options[process.argv[i].replace(/^--/, "")] = process.argv[i + 1];
for (const name of ["toolchain", "driver", "assets", "out"]) {
  if (!options[name]) { console.error(`prebuild_templates: --${name} <path> is needed`); process.exit(2); }
}

// The driver is an ES module the page loads as one; a copy with .mjs for Node.
const driver = path.join(fs.mkdtempSync("/tmp/prebuild-"), "toolchain_driver.mjs");
fs.copyFileSync(options.driver, driver);
const { compileWithToolchain } = await import(driver);

const read = (name) => {
  const file = path.join(options.toolchain, name);
  if (fs.existsSync(file + ".gz")) return new Uint8Array(zlib.gunzipSync(fs.readFileSync(file + ".gz")));
  return new Uint8Array(fs.readFileSync(file));
};
const manifest = JSON.parse(fs.readFileSync(path.join(options.toolchain, "manifest.json"), "utf8"));
const version = String(manifest.version || 1);
const blob = read(manifest.bundle);
const files = new Map();
for (const entry of manifest.files) files.set(entry.path, blob.subarray(entry.offset, entry.offset + entry.size));
const compiled = (entry) => () => {
  const parts = (Array.isArray(entry) ? entry : [entry]).map(read);
  const bytes = new Uint8Array(parts.reduce((n, part) => n + part.length, 0));
  let at = 0;
  for (const part of parts) { bytes.set(part, at); at += part.length; }
  return WebAssembly.compile(bytes);
};
const toolchain = { manifest, files, modules: { frontend: compiled(manifest.frontend), linker: compiled(manifest.linker) } };

const folder = path.join(options.out, version);
fs.mkdirSync(folder, { recursive: true });
const templates = fs.readdirSync(options.assets).filter((name) => name.endsWith(".swift")).sort();
if (templates.length === 0) { console.error(`prebuild_templates: no templates in ${options.assets}`); process.exit(1); }
let total = 0;
const index = [];
for (const name of templates) {
  const source = fs.readFileSync(path.join(options.assets, name), "utf8");
  const started = Date.now();
  const result = await compileWithToolchain(toolchain, source);
  if (!result.ok) {
    console.error(`prebuild_templates: ${name} didn't build:\n${String(result.diagnostics).slice(0, 4000)}`);
    process.exit(1);
  }
  // The key the worker computes: SHA-256 of the source's UTF-8, in hex.
  const key = createHash("sha256").update(source, "utf8").digest("hex");
  const gzipped = zlib.gzipSync(result.wasm, { level: 9 });
  fs.writeFileSync(path.join(folder, key + ".wasm.gz"), gzipped);
  // The build's own length and SHA-256, which the worker checks it against
  // (a truncated or damaged file is never run).
  index.push({ asset: name, sha256: key, file: key + ".wasm.gz", bytes: result.wasm.length,
    wasmSha256: createHash("sha256").update(result.wasm).digest("hex") });
  total += gzipped.length;
  console.log(`prebuild_templates: ${name}: ${result.wasm.length} bytes, ${gzipped.length} gzipped, ` +
    `in ${((Date.now() - started) / 1000).toFixed(1)} s (${key.slice(0, 12)})`);
}
fs.writeFileSync(path.join(folder, "index.json"), JSON.stringify({ version, templates: index }, null, 1) + "\n");
console.log(`prebuild_templates: ${templates.length} templates, ${total} bytes gzipped, in ${folder}`);
