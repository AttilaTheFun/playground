#!/bin/bash
# Exercise the actual shipped worker with a recording fetch implementation.
set -euo pipefail
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
node - "$@" <<'JS'
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const [site, developer] = process.argv.slice(2);
const read = file => fs.readFileSync(file, "utf8");
const worker = read(path.join(site, "compiler_worker.js"));
const extra = read(developer);
const source = "// Unique local dummy source, never a request body";

function scan(directory) {
  for (const name of fs.readdirSync(directory)) {
    const file = path.join(directory, name);
    if (fs.statSync(file).isDirectory()) scan(file);
    else if (/\.(html|m?js)$/.test(name)) {
      assert.doesNotMatch(read(file), /\/compile\b/, file);
    }
  }
}

async function check({ mode, local = true, dev = false, scope, scene = false, optIn = false }) {
  const location = new URL((local ? "http://127.0.0.1:8090" : "https://app.invalid") +
                           "/compiler_worker.js?compiler=dev");
  const messages = [], requests = [];
  const self = { location, postMessage: message => messages.push(message) };
  async function fetch(url, options = {}) {
    requests.push({ url, ...options });
    if (url === "/compile") return new Response("dev diagnostics", { status: 422 });
    if (url.endsWith("manifest.json")) {
      if (mode === "offline") throw Error("offline");
      if (mode === "broken") return new Response("not JSON");
      if (mode === "no SDK") return Response.json({ version: 1, bundle: "sdk.bin" });
    }
    return new Response("", { status: 404 });
  }
  vm.runInNewContext(worker + (dev ? "\n" + extra : ""), { self, URL, fetch });
  await self.onmessage({ data: { id: 1, scope, probe: true } });
  await self.onmessage({ data: { id: 2, scope, source, scene } });
  assert.equal(messages.length, 2);
  if (optIn) {
    assert.equal(messages[0].status, "dev");
    assert.equal(messages[1].diagnostics, "dev diagnostics");
    assert.equal(requests.length, 1);
    assert.equal(requests[0].url, "/compile");
    assert.equal(requests[0].method, "POST");
    assert.equal(requests[0].body, source);
    assert.equal(requests[0].redirect, "error");
  } else {
    if (!scene) assert.equal(messages[1].unavailable, true);
    for (const request of requests) {
      assert.equal(request.method ?? "GET", "GET");
      assert.equal(request.body, undefined);
      assert.notEqual(request.url, "/compile");
      assert(!request.url.includes(source));
    }
  }
}

async function failedCompiler() {
  const context = vm.createContext({ self: { location: new URL("https://app.invalid/") }, URL });
  vm.runInContext(worker, context);
  vm.runInContext('toolchain = { modules: { frontend: async () => ({}), linker: async () => ({}) } }', context);
  for (const error of [new RangeError(source), new WebAssembly.RuntimeError(source), new Error(source)]) {
    const result = await context.invokeCompiler(async tool => {
      await tool.modules.frontend();
      throw error;
    }, source);
    assert.match(result.diagnostics, /^The Swift compiler stopped\./);
    assert(!result.diagnostics.includes(source));
    if (error.name === "RangeError") assert.match(result.diagnostics, /memory/);
  }
  const diagnostics = { ok: false, diagnostics: "App.swift:2:1: expected declaration" };
  assert.equal(await context.invokeCompiler(async () => diagnostics, source), diagnostics);
  vm.runInContext('toolchain.modules.linker = async () => { throw Error("missing linker") }', context);
  await assert.rejects(context.invokeCompiler(async tool => {
    await tool.modules.frontend();
    await tool.modules.linker();
  }, source), /missing linker/);
}

(async () => {
  scan(site);
  await failedCompiler();
  for (const mode of ["missing", "offline", "broken", "no SDK"]) {
    for (const local of [true, false]) {
      await check({ mode, local, scope: "standalone" });
      await check({ mode, local, scope: "folder" });
    }
    await check({ mode, dev: true, scope: "folder" });
    await check({ mode, dev: true, scope: "local" });
    await check({ mode, dev: true });
  }
  await check({ dev: true, local: false, scope: "standalone" });
  await check({ dev: true, scope: "standalone", optIn: true });
  await check({ dev: true, scope: "folder", scene: true });
  console.log("Static app, imported files and scenes stay local. Development serves standalone builds only.");
})().catch(error => { console.error(error); process.exitCode = 1; });
JS
