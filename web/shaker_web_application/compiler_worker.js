// The compile worker: turns App.swift into a runnable iso_hot reactor.
//
// The published app compiles in this browser only. The toolchain manifest
// lists swift-frontend.wasm, wasm-ld.wasm, the resource dir and SDK archives.
// A missing or broken bundle is a recoverable error. Source stays local.
//
// Messages: { id, source } in; { id, ok, wasm?, diagnostics? } out.
let toolchain = null;   // { manifest, files: Map<path, Uint8Array> } once loaded
let toolchainState = "unknown";

async function loadToolchain() {
  if (toolchain || toolchainState === "absent") return;
  try {
    // The manifest is revalidated every load (a cheap ETag check); the big
    // files it names are fetched under its version (the content's hash),
    // so a cached copy is only ever the one this manifest describes. A
    // stale manifest from the HTTP cache paired an old SDK with a newer page.
    const response = await fetch("./toolchain/manifest.json", { cache: "no-cache" });
    if (!response.ok) { toolchainState = "absent"; return; }
    const manifest = await response.json();
    const version = String(manifest.version || 1);
    const versioned = (name) => "./toolchain/" + name + "?v=" + encodeURIComponent(version);
    const files = new Map();
    if (manifest.bundle) {
      // One blob, sliced by the manifest's offsets (thousands of small
      // module files would be thousands of fetches otherwise).
      // Prefer the gzipped blob (a static host serves it as-is); fall back
      // to the raw one when only that is published.
      let response = await fetch(versioned(manifest.bundle + ".gz"), { cache: "force-cache" });
      let blob;
      if (response.ok) {
        const bytes = new Uint8Array(await response.arrayBuffer());
        blob = bytes[0] === 0x1f && bytes[1] === 0x8b
          ? new Uint8Array(await new Response(new Blob([bytes]).stream().pipeThrough(new DecompressionStream("gzip"))).arrayBuffer())
          : bytes;
      } else {
        response = await fetch(versioned(manifest.bundle), { cache: "force-cache" });
        blob = new Uint8Array(await response.arrayBuffer());
      }
      for (const entry of manifest.files || []) files.set(entry.path, blob.subarray(entry.offset, entry.offset + entry.size));
    } else {
      for (const entry of manifest.files || []) {
        const bytes = new Uint8Array(await (await fetch(versioned(entry.path), { cache: "force-cache" })).arrayBuffer());
        files.set(entry.path, bytes);
      }
    }
    // The compiler and linker binaries: outside the blob (too big), each a
    // file or a list of parts, gzipped on the host. They are compiled
    // STREAMING straight from the (inflated) response — the browser's code
    // cache then keys on the URL and skips the ~100 MB compile on later
    // loads — and kept as WebAssembly.Module objects, not bytes.
    const cacheName = "iso-toolchain-v" + version;
    if (self.caches) {
      // Earlier toolchains' compilers (~150 MB each) go.
      for (const name of await caches.keys()) {
        if (name.startsWith("iso-toolchain-") && name !== cacheName) await caches.delete(name);
      }
    }
    const cache = await (self.caches ? caches.open(cacheName) : null);
    // So do this one's kept from another address of the site's (it was at
    // playground/ until 0.60): they are never asked for again.
    if (cache) {
      const here = new URL("./", self.location.href).href;
      try { for (const request of await cache.keys()) if (!request.url.startsWith(here)) await cache.delete(request); } catch (_) {}
    }
    const fetchCached = async (url) => {
      if (cache) { const hit = await cache.match(url); if (hit) return hit; }
      const response = await fetch(url);
      if (response.ok && cache) { try { await cache.put(url, response.clone()); } catch (_) {} }
      return response;
    };
    // A host may serve `.gz` with Content-Encoding (already inflated by the
    // browser) or as plain bytes: sniff the gzip magic instead of assuming.
    const inflated = async (response) => {
      const bytes = new Uint8Array(await response.arrayBuffer());
      if (bytes[0] === 0x1f && bytes[1] === 0x8b) {
        return new Response(new Blob([bytes]).stream().pipeThrough(new DecompressionStream("gzip"))).body;
      }
      return new Blob([bytes]).stream();
    };
    const partStream = async (name) => {
      const gz = await fetchCached(versioned(name + ".gz"));
      if (gz.ok) return inflated(gz);
      const raw = await fetchCached(versioned(name));
      if (!raw.ok) throw new Error("toolchain: missing " + name);
      return raw.body;
    };
    const compileEntry = async (entry) => {
      const names = Array.isArray(entry) ? entry : [entry];
      // Parts concatenate into one stream.
      const streams = await Promise.all(names.map(partStream));
      const joined = new ReadableStream({
        async start(controller) {
          for (const stream of streams) {
            const reader = stream.getReader();
            for (;;) { const { done, value } = await reader.read(); if (done) break; controller.enqueue(value); }
          }
          controller.close();
        },
      });
      return WebAssembly.compileStreaming(new Response(joined, { headers: { "Content-Type": "application/wasm" } }));
    };
    // Each tool compiled when its step starts, not both up front: the
    // driver drops the frontend before it links, so only one of the two
    // (their machine code and their memory) is alive at a time
    // (shaker#117: a build on a 4 GB iPhone was at Safari's limit).
    // A step's compile reads the Cache Storage copy, and the browser's code
    // cache keyed on it.
    toolchain = { manifest, files, modules: {
      frontend: () => compileEntry(manifest.frontend),
      linker: () => compileEntry(manifest.linker),
    } };
    toolchainState = "wasm";
  } catch (error) {
    toolchainState = "absent";
  }
}

async function compileInBrowser(source) {
  // Wired when tools/browser_toolchain produces the bundle: instantiate
  // swift-frontend.wasm with a WASI shim + virtual FS (resource dir, SDK
  // modules, work/main.swift), run `-frontend -c …`, then wasm-ld.wasm.
  const { compileWithToolchain } = await import("./toolchain_driver.js");
  return invokeCompiler(compileWithToolchain, source);
}

// The driver requests each module just before using it. Distinguish a
// download failure from a running compiler trap without exposing an error
// message that might include the source, a local path or a stack trace.
async function invokeCompiler(compile, source) {
  let active;
  const load = async name => {
    active = undefined;
    const module = await toolchain.modules[name]();
    active = name;
    return module;
  };
  const modules = { frontend: () => load("frontend"), linker: () => load("linker") };
  try {
    return await compile({ ...toolchain, modules }, source);
  } catch (error) {
    if (!active) throw error;
    const reason = error?.name === "RangeError" || /out of memory|memory allocation/i.test(error?.message)
      ? "The browser could not allocate enough memory."
      : error?.name === "RuntimeError"
        ? "The compiler hit a WebAssembly trap."
        : active === "linker" ? "The linker closed unexpectedly." : "The compiler closed unexpectedly.";
    return { ok: false, diagnostics: "The Swift compiler stopped. " + reason };
  }
}

// --- Builds kept ---------------------------------------------------------------
// A build is kept by its source's SHA-256 under the toolchain's version, so
// building an unchanged project again (a reload, a second Run) needs no
// toolchain at all: loading it alone holds about 800 MB, and a build peaks
// near twice that, which Safari on a 4 GB iPhone ends the page for
// (shaker#117). The newest KEPT_BUILDS stay; an older toolchain's go.
// The key also carries the site's own stamp (this worker's ?v=, the
// site's content hash), so a deploy that changes the page's runtime and
// not the toolchain still builds afresh. Every step is best effort: a
// browser that refuses storage builds as before.
const KEPT_BUILDS = 8;
let toolchainVersion;   // the manifest's version; null with no in-browser toolchain
const siteStamp = new URL(self.location.href).searchParams.get("v") || "";

async function currentToolchainVersion() {
  if (toolchainVersion !== undefined) return toolchainVersion;
  try {
    const response = await fetch("./toolchain/manifest.json", { cache: "no-cache" });
    toolchainVersion = response.ok ? String((await response.json()).version || 1) : null;
  } catch (_) {
    toolchainVersion = null;
  }
  return toolchainVersion;
}

async function buildsCache() {
  return self.caches ? caches.open("iso-builds") : null;
}

/** The folder of a toolchain's builds on this site. */
function buildsFolder(version) {
  return "/builds/" + encodeURIComponent(version + "~" + siteStamp) + "/";
}

/** SHA-256 of the source's UTF-8, in hex: the kept builds' and the
 *  prebuilt templates' key (prebuild_templates.mjs computes the same). */
async function sourceDigest(source) {
  const digest = new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(source)));
  return Array.from(digest, (b) => b.toString(16).padStart(2, "0")).join("");
}

async function buildKey(version, source) {
  return "." + buildsFolder(version) + await sourceDigest(source);
}

/** The site's prebuilt templates for this toolchain (prebuilt/<version>/
 *  index.json, written by prebuild_templates.mjs): asset, SHA-256 and file
 *  of each. Empty when the site has none. */
let prebuiltIndex = null;
async function prebuiltTemplates(version) {
  if (!prebuiltIndex) {
    prebuiltIndex = fetch("./prebuilt/" + encodeURIComponent(version) + "/index.json")
      .then((response) => (response.ok ? response.json() : { templates: [] }))
      // An index for another toolchain (a misplaced file) is no index.
      .then((index) => (String(index.version) === String(version) ? index.templates || [] : []))
      .catch(() => []);
  }
  return prebuiltIndex;
}

/** A template's build the site ships, for a project whose source is an
 *  unedited template: no compiler needed. The source is matched against the
 *  index here, so only a template's own build is ever asked for (an edited
 *  project's digest never leaves the browser): by SHA-256 where the page has
 *  Web Crypto, else, on an insecure origin, by comparing it with the
 *  templates' own .swift files. Null when there is none, or on any failure
 *  (a build then compiles). */
async function prebuiltBuild(version, source) {
  if (!version) return null;
  try {
    const templates = await prebuiltTemplates(version);
    if (templates.length === 0) return null;
    let match = null;
    if (self.crypto && crypto.subtle) {
      const digest = await sourceDigest(source);
      match = templates.find((entry) => entry.sha256 === digest) || null;
    } else {
      for (const entry of templates) {
        const response = await fetch("./assets/" + encodeURIComponent(entry.asset));
        if (response.ok && (await response.text()) === source) { match = entry; break; }
      }
    }
    if (!match) return null;
    const response = await fetch("./prebuilt/" + encodeURIComponent(version) + "/" + encodeURIComponent(match.file));
    if (!response.ok) return null;
    const bytes = new Uint8Array(await response.arrayBuffer());
    // A host may serve it with Content-Encoding (inflated already) or as is.
    const wasm = bytes[0] === 0x1f && bytes[1] === 0x8b
      ? new Uint8Array(await new Response(new Blob([bytes]).stream().pipeThrough(new DecompressionStream("gzip"))).arrayBuffer())
      : bytes;
    // Exactly the build that was packaged: its length always, its SHA-256
    // where the page has Web Crypto (a secure origin). Anything else
    // compiles. On an insecure origin (a phone on the LAN) a same-length
    // change goes unseen; Pages is HTTPS.
    if (wasm.length !== match.bytes) return null;
    if (self.crypto && crypto.subtle && match.wasmSha256) {
      const digest = new Uint8Array(await crypto.subtle.digest("SHA-256", wasm));
      if (Array.from(digest, (b) => b.toString(16).padStart(2, "0")).join("") !== match.wasmSha256) return null;
    }
    return wasm[0] === 0 && wasm[1] === 0x61 && wasm[2] === 0x73 && wasm[3] === 0x6d ? wasm : null;
  } catch (_) {
    return null;
  }
}

async function keptBuild(version, source) {
  if (!version) return null;
  try {
    const cache = await buildsCache();
    if (!cache) return null;
    const hit = await cache.match(await buildKey(version, source));
    return hit ? new Uint8Array(await hit.arrayBuffer()) : null;
  } catch (_) {
    return null;
  }
}

async function keepBuild(version, source, wasm) {
  if (!version) return;
  try {
    const cache = await buildsCache();
    if (!cache) return;
    const key = await buildKey(version, source);
    await cache.delete(key);
    await cache.put(key, new Response(wasm, { headers: { "Content-Type": "application/wasm" } }));
    // Keys come back oldest first: another toolchain's, then all but the newest few.
    const keys = await cache.keys();
    const current = buildsFolder(version);
    const ours = keys.filter((request) => new URL(request.url).pathname.includes(current));
    for (const request of keys) if (!ours.includes(request)) await cache.delete(request);
    for (const request of ours.slice(0, Math.max(0, ours.length - KEPT_BUILDS))) await cache.delete(request);
  } catch (_) {}
}

self.onmessage = async (event) => {
  const { id, source, probe, target } = event.data;
  if (event.data.scene === true) {
    try {
      const { buildScene, evaluateScene } = await import("./scene_builder.js");
      const { code, values = "{}" } = event.data;
      if (code) {
        self.postMessage({ document: await evaluateScene(code, values) });
        return;
      }
      await loadToolchain();
      if (toolchainState !== "wasm") throw Error("Local Swift compiler unavailable");
      self.postMessage(await buildScene(toolchain, source, values));
    } catch (error) {
      self.postMessage({ diagnostics: String(error.message || error).slice(0, 4096) });
    }
    return;
  }
  if (probe) {
    // The manifest says whether there is a toolchain; the toolchain itself
    // loads only for a build.
    const status = (await currentToolchainVersion()) ? "wasm" : "none: no toolchain bundle";
    self.postMessage({ id, status });
    return;
  }
  try {
    // A target is never an App.swift template or a standalone build.
    // Keep it out of both the single-source cache and the dev server.
    let version;
    if (target !== undefined) {
      // Swift limits the original UTF-8 sources to 4 MiB. Leave room
      // here for generated imports and the selected preview's wrapper.
      if (event.data.scope !== "local" || source !== undefined || !Array.isArray(target) ||
          target.length < 2 || target.length > 256 || target.some(file => typeof file !== "string") ||
          target.reduce((size, file) => size + file.length, 0) > 5 * 1024 * 1024) {
        self.postMessage({ id, ok: false, diagnostics: "Invalid local Swift target." });
        return;
      }
    } else {
      if (typeof source !== "string") {
        self.postMessage({ id, ok: false, diagnostics: "Expected a single Swift source." });
        return;
      }
      version = await currentToolchainVersion();
      const kept = (await keptBuild(version, source)) || (await prebuiltBuild(version, source));
      if (kept) {
        self.postMessage({ id, ok: true, wasm: kept }, [kept.buffer]);
        return;
      }
    }
    await loadToolchain();
    if (toolchainState !== "wasm") {
      self.postMessage({ id, ok: false, unavailable: true });
      return;
    }
    const result = await compileInBrowser(target ?? source);
    if (result.ok) {
      // Kept under the version of the toolchain that built it (a deploy
      // between the manifest read above and the load can't mix them).
      if (target === undefined) await keepBuild(String(toolchain.manifest.version ?? version), source, result.wasm);
      self.postMessage({ id, ok: true, wasm: result.wasm }, [result.wasm.buffer]);
    } else {
      self.postMessage({ id, ok: false, diagnostics: result.diagnostics });
    }
  } catch (error) {
    // Source diagnostics come back as an ordinary unsuccessful result.
    // The driver or one of its compiler modules failed to load or start.
    self.postMessage({ id, ok: false, unavailable: true });
  }
};
