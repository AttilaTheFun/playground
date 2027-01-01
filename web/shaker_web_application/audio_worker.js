// A private Swift media processor, separate from the page's UI and compiler.
// No preopened directories, project APIs or user code.
import { MemFS, WASI } from "./toolchain_driver.js";

self.onmessage = ({ data }) => {
    try {
        const limit = 8 * 1024 * 1024;
        if (typeof data.input !== "string" || data.input.length > limit) throw RangeError();
        const bytes = new TextEncoder().encode(data.input);
        if (!bytes.length || bytes.length > limit) throw RangeError();
        const wasi = new WASI({ fs: new MemFS(), preopens: [] });
        const instance = new WebAssembly.Instance(data.module, {
            wasi_snapshot_preview1: wasi.imports,
            shaker: { progress(value) {
                if (data.report && Number.isFinite(value)) postMessage({ progress: value });
            } },
        });
        const api = instance.exports;
        wasi.memory = api.memory;
        api._initialize();
        const input = api.malloc(bytes.length);
        const output = api.malloc(limit);
        if (!input || !output) throw RangeError();
        new Uint8Array(api.memory.buffer, input, bytes.length).set(bytes);
        const count = api.shaker_audio(input, bytes.length, output, limit);
        if (count <= 0 || count > limit) throw RangeError();
        postMessage(new TextDecoder("utf-8", { fatal: true }).decode(
            new Uint8Array(api.memory.buffer, output, count)));
    } catch {
        postMessage(null);
    }
};
