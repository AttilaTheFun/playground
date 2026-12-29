// Only imported inside the dedicated scene worker. Scene builds never
// fall back to a server, modify project caches, or link the UI host.
import { compileWithToolchain, MemFS, WASI } from "./toolchain_driver.js";


async function sceneKit(base) {
    const response = await fetch("./toolchain/scene-sdk.json", { cache: "no-cache" });
    if (!response.ok) throw Error("Scene SDK unavailable");
    const sdk = await response.json();
    if (sdk.toolchain !== base.manifest.version || !/^scene-[a-f0-9]{20}\.bin\.gz$/.test(sdk.bundle)) {
        throw Error("Scene SDK does not match this compiler");
    }
    const payload = await fetch("./toolchain/" + sdk.bundle);
    if (!payload.ok) throw Error("Missing scene modules");
    const bytes = new Uint8Array(await payload.arrayBuffer());
    const blob = bytes[0] === 0x1f && bytes[1] === 0x8b
        ? new Uint8Array(await new Response(new Blob([bytes]).stream().pipeThrough(new DecompressionStream("gzip"))).arrayBuffer())
        : bytes;
    const files = new Map(base.files);
    for (const { path, offset, size } of sdk.files) files.set(path, blob.subarray(offset, offset + size));
    const manifest = { ...base.manifest, sdk: {
        ...base.manifest.sdk, archives: sdk.archives, exports: ["shakerPrepare", "shakerBuild", "shakerLength"],
    }};
    return { manifest, files, modules: base.modules, scene: true };
}

export async function evaluateScene(code, values) {
    // Only basic process, clock, diagnostic and random services. No file
    // descriptors for directories, host objects, networking or app bridge.
    let diagnostic = "";
    const wasi = new WASI({ fs: new MemFS(), preopens: [], onOutput(_, line) {
        diagnostic = (diagnostic + line).slice(0, 4096);
    }});
    const allowed = new Set(["args_get","args_sizes_get","environ_get","environ_sizes_get",
        "clock_res_get","clock_time_get","fd_write","random_get","proc_exit"]);
    const imports = Object.create(null);
    const api = wasi.imports;
    for (const entry of WebAssembly.Module.imports(code)) {
        if (entry.module !== "wasi_snapshot_preview1" || entry.kind !== "function") {
            throw Error("Unexpected scene import " + entry.module + "." + entry.name);
        }
        imports[entry.name] = allowed.has(entry.name) ? api[entry.name] : () => 8; // BADF
    }
    const { exports: run } = await WebAssembly.instantiate(code, { wasi_snapshot_preview1: imports });
    wasi.memory = run.memory;
    run._initialize();
    const input = new TextEncoder().encode(values);
    const at = run.shakerPrepare(input.length) >>> 0;
    if (!at || at + input.length > run.memory.buffer.byteLength) throw Error("Invalid scene inputs");
    new Uint8Array(run.memory.buffer, at, input.length).set(input);
    const start = run.shakerBuild() >>> 0;
    const length = run.shakerLength() >>> 0;
    if (!start || !length || length > 8 * 1024 * 1024 || start + length > run.memory.buffer.byteLength) {
        throw Error(diagnostic || "Invalid scene or scene exceeds 8 MiB");
    }
    const json = new TextDecoder("utf-8", { fatal: true }).decode(new Uint8Array(run.memory.buffer, start, length));
    if (!json.trimStart().startsWith("{")) throw Error("Expected a Shaker document");
    return json;
}

export async function buildScene(base, source, values) {
    if (!base || source.length > 128 * 1024) throw Error("Missing compiler or source exceeds 128 KiB");
    const harness = await fetch("./assets/SceneHarness.txt", { cache: "no-cache" });
    if (!harness.ok) throw Error("Missing scene harness");
    const bridge = await harness.text();
    const result = await compileWithToolchain(await sceneKit(base), source + "\n" + bridge);
    if (!result.ok) throw Error(result.diagnostics.slice(0, 4096));
    self.postMessage({ evaluating: true });
    const code = await WebAssembly.compile(result.wasm);
    const document = await evaluateScene(code, values);
    return { document, code };
}
