// This worker runs only a compiler-produced command. Its instance receives
// WASI imports with stdio, empty environment and only the declared resources.
// No picker, storage, network service, GUI bridge or toolchain files.
import { MemFS, WASI } from "./toolchain_driver.js";

const encoder = new TextEncoder();
const decoders = [null, new TextDecoder(), new TextDecoder()];
let memory, input, ended, resume;
let budget = 1024 * 1024, writes = 16384;
class OutputLimit extends Error {}
class Exit extends Error {
    constructor(code) { super(); this.code = code; }
}

function vectors(ptr, count) {
    if (count > 1024 || count < 0) throw new RangeError();
    const fields = new DataView(memory.buffer);
    const buffers = [];
    for (let i = 0; i < count; ++i) {
        buffers.push(new Uint8Array(memory.buffer, fields.getUint32(ptr, true), fields.getUint32(ptr + 4, true)));
        ptr += 8;
    }
    return buffers;
}

function write(fd, ptr, count, result) {
    if (fd !== 1 && fd !== 2) return 8; // WASI EBADF
    let length = 0, text = "";
    if (--writes < 0) throw new OutputLimit();
    for (const bytes of vectors(ptr, count)) {
        budget -= bytes.length;
        if (budget < 0) throw new OutputLimit();
        text += decoders[fd].decode(bytes, { stream: true });
        length += bytes.length;
    }
    if (text) postMessage({ stream: fd, text });
    new DataView(memory.buffer).setUint32(result, length, true);
    return 0;
}

function read(fd, ptr, count, result) {
    if (fd !== 0) return 8;
    const buffers = vectors(ptr, count);
    if (!input.length && !ended && buffers.some(buffer => buffer.length)) {
        // JS promise integration suspends the current Swift stack. One line
        // resumes precisely this read, without re-running the program.
        return new Promise(resolve => {
            resume = () => resolve(read(fd, ptr, count, result));
            postMessage({ waiting: true });
        });
    }
    let length = 0;
    for (const buffer of buffers) {
        const part = input.subarray(0, buffer.length);
        buffer.set(part);
        input = input.subarray(part.length);
        length += part.length;
        if (!input.length) break;
    }
    new DataView(memory.buffer).setUint32(result, length, true);
    return 0;
}

function finish(event) {
    for (const stream of [1, 2]) {
        const text = decoders[stream].decode();
        if (text) postMessage({ stream, text });
    }
    postMessage(event);
}

async function run({ wasm, title, input: initial, interactive, resources = [] }) {
    ended = !interactive;
    input = encoder.encode(initial && !initial.endsWith("\n") ? initial + "\n" : initial);
    // These paths and bytes belong to the same validated build snapshot.
    // Each invocation starts with fresh copies, mounted read-only.
    const fs = new MemFS();
    for (const [index, files] of resources.entries()) {
        for (const { path, data } of files) {
            fs.put("/tmp/shaker-bundle-" + index + "/" + path, Uint8Array.from(atob(data), c => c.charCodeAt(0)));
        }
    }
    const wasi = new WASI({ fs, args: [title], preopens: fs.files.size ? ["/tmp"] : [] });
    const imports = wasi.imports;
    const open = imports.path_open, fileRead = imports.fd_read;
    imports.path_open = (...args) => args[4] & ~2 ? 69 : open(...args); // No create or truncate.
    for (const name of ["fd_pwrite", "fd_filestat_set_size", "fd_renumber", "path_create_directory",
        "path_remove_directory", "path_unlink_file", "path_rename", "path_symlink", "path_link"]) {
        imports[name] = () => 69; // EROFS
    }
    const readFD = (fd, ...args) => fd > 2 ? fileRead(fd, ...args) : read(fd, ...args);
    imports.fd_write = write;
    imports.fd_read = interactive ? new WebAssembly.Suspending(readFD) : readFD;
    imports.proc_exit = code => { throw new Exit(code); };

    const module = await WebAssembly.compile(wasm);
    if (WebAssembly.Module.imports(module).some(item =>
        item.module !== "wasi_snapshot_preview1" || item.kind !== "function" || !Object.hasOwn(imports, item.name))) {
        finish({ failure: "This command requires services outside the browser terminal." });
        return;
    }
    const instance = new WebAssembly.Instance(module, { wasi_snapshot_preview1: imports });
    const api = instance.exports;
    wasi.memory = memory = api.memory;
    api._initialize();
    // Preserve prompts that have no trailing newline, including while main
    // is waiting on stdin. stdout/stderr are addresses of WASI libc globals.
    for (const symbol of [api.stdout, api.stderr]) {
        api.setbuf(new DataView(memory.buffer).getUint32(symbol.value, true), 0);
    }
    const main = interactive ? WebAssembly.promising(api.__main_void) : api.__main_void;
    const exitCode = await main();
    api.fflush(0);
    finish({ exitCode });
}

self.onmessage = ({ data }) => {
    if (data.wasm && !memory) {
        run(data).catch(error => {
            if (error instanceof Exit) finish({ exitCode: error.code });
            else if (error instanceof OutputLimit) finish({ failure: "Stopped at the terminal output limit." });
            else finish({ failure: "The WebAssembly command stopped unexpectedly." });
        });
    } else if (resume) {
        const wake = resume;
        resume = undefined;
        ended = data.eof;
        input = encoder.encode(ended ? "" : data.line + "\n");
        wake();
    }
};
