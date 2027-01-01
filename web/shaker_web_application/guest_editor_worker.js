// One browser worker, one reviewed module, one action. Never import the app's
// WASI, Swift FFI, project, network, storage, or renderer services here.
const encoder = new TextEncoder();
const decoder = new TextDecoder("utf-8", { fatal: true, ignoreBOM: true });
const invalid = () => { throw new Error("Invalid guest"); };
const require = condition => { if (!condition) invalid(); };

// Browser WebAssembly has no store resource limiter. Accept a single defined,
// unshared wasm32 memory with an explicit maximum and bounded funcref table.
// Restrict types to numeric functions so a guest can't allocate a second
// object heap using Wasm GC. Check ABI signatures before JS coerces arguments.
// The WebAssembly engine independently validates the entire binary.
function preflight(bytes, tool = false) {
    require(bytes instanceof Uint8Array && bytes.length <= 32 * 1024 * 1024);
    require([0, 97, 115, 109, 1, 0, 0, 0].every((value, i) => bytes[i] === value));
    let offset = 8, end = bytes.length, memory = false, sectionCount = 0;
    const types = [], functions = [];
    const required = new Map(tool ? [
        ["_initialize", ">"], ["shaker_tool_alloc", "i>i"], ["shaker_tool_call", "iii>i"],
    ] : [
        ["_initialize", ">"], ["iso_hot_render", ">"], ["iso_hot_start", "dd>"],
        ["iso_hot_alloc", "i>i"], ["iso_hot_free", "i>"], ["iso_hot_event", "iiii>"],
        ["shaker_editor_load", "ii>i"], ["shaker_editor_change", "ii>i"],
    ]);
    function word() {
        let value = 0;
        for (let shift = 0; shift < 35; shift += 7) {
            require(offset < end);
            const byte = bytes[offset++];
            require(shift < 28 || byte < 16);
            value += (byte & 127) * 2 ** shift;
            if (byte < 128) return value;
        }
        invalid();
    }
    function limits(max) {
        require(word() === 1);
        const initial = word(), maximum = word();
        require(initial <= maximum && maximum <= max);
    }
    function name() {
        const size = word();
        require(size <= 256 && offset + size <= end);
        const text = decoder.decode(bytes.subarray(offset, offset + size));
        offset += size;
        return text;
    }
    function values() {
        const count = word();
        require(count <= 256 && offset + count <= end);
        let result = "";
        for (let i = 0; i < count; i++) {
            const value = bytes[offset++];
            require(value >= 0x7c && value <= 0x7f);
            result += "iIfd"[0x7f - value];
        }
        return result;
    }
    while (offset < bytes.length) {
        require(!tool || ++sectionCount <= 4096);
        const section = bytes[offset++];
        end = bytes.length;
        const size = word();
        end = offset + size;
        require(end <= bytes.length && section <= 12 && section !== 8); // explicit initialization
        if (section === 1) {
            const count = word();
            require(count + types.length <= 4_096);
            for (let i = 0; i < count; i++) {
                require(bytes[offset++] === 0x60);
                types.push(values() + ">" + values());
            }
        } else if (section === 2) {
            const count = word();
            require(count + functions.length <= 64);
            for (let i = 0; i < count; i++) {
                const namespace = name();
                const key = name();
                require(bytes[offset++] === 0);
                const type = types[word()];
                if (key === "render_tree") require(type === "iiii>");
                if (["random_get", "args_sizes_get", "environ_sizes_get"].includes(key)) require(type === "ii>i");
                if (tool) {
                    const result = type.slice(type.indexOf(">") + 1);
                    if (namespace === "wasi_snapshot_preview1" && key !== "proc_exit") require(result === "i");
                    if (namespace === "swift_ffi" && key === "dependency_get") require(result === "I");
                    if (namespace === "iso_hot" && key === "host_value") require(result === "i");
                    if (key === "foreign_release" || key === "log") require(result === "");
                }
                functions.push(type);
            }
        } else if (section === 3) {
            const count = word();
            require(count + functions.length <= 200_000);
            for (let i = 0; i < count; i++) functions.push(types[word()]);
        } else if (section === 4) {
            require(word() === 1 && bytes[offset++] === 0x70);
            limits(200_000);
        } else if (section === 5) {
            require(!memory && word() === 1);
            limits(2_048); // 128 MiB
            memory = true;
        } else if (section === 7) {
            const count = word();
            require(count <= 128);
            for (let i = 0; i < count; i++) {
                const key = name(), kind = bytes[offset++], index = word();
                if (!required.has(key)) continue;
                require(kind === 0 && functions[index] === required.get(key));
                required.delete(key);
            }
        } else {
            if ([6, 9, 11].includes(section) || (tool && section === 12)) require(word() <= 32_768);
            offset = end;
        }
        require(offset === end);
    }
    require(memory && !required.size);
}

let exports, frame, frames = 0;
function region(pointer, length) {
    const offset = pointer >>> 0;
    const buffer = exports.memory.buffer;
    require(Number.isInteger(length) && length >= 0 && offset + length <= buffer.byteLength);
    return new Uint8Array(buffer, offset, length);
}

function bindings(module, tool = false) {
    const none = () => {};
    function sizes(count, size) {
        region(count, 4).fill(0);
        region(size, 4).fill(0);
        return 0;
    }
    const wasi = Object.assign(Object.create(null), {
        args_sizes_get: sizes, environ_sizes_get: sizes, args_get: () => 0, environ_get: () => 0,
        fd_prestat_get: () => 8, proc_exit: invalid,
        random_get(pointer, size) {
            require((size >>> 0) <= 4096);
            crypto.getRandomValues(region(pointer, size));
            return 0;
        },
    });
    // The linked Swift runtime declares these even for a value-only view.
    // No file, timer, or process service is connected.
    for (const name of [
        "clock_res_get", "clock_time_get", "fd_close", "fd_fdstat_get", "fd_fdstat_set_flags",
        "fd_filestat_get", "fd_filestat_set_size", "fd_filestat_set_times", "fd_pread",
        "fd_prestat_dir_name", "fd_read", "fd_readdir", "fd_seek", "fd_sync", "fd_write",
        "path_create_directory", "path_filestat_get", "path_filestat_set_times", "path_link",
        "path_open", "path_readlink", "path_remove_directory", "path_rename", "path_symlink",
        "path_unlink_file", "poll_oneoff",
    ]) wasi[name] = () => 52;
    const imports = {
        wasi_snapshot_preview1: wasi,
        swift_ffi: {
            dependency_get: () => 0n, foreign_release: none, closure_invoke: invalid,
            task_enqueue: invalid, task_enqueue_after: invalid,
        },
        iso_hot: {
            epoch_millis: () => Date.now(), host_value: () => -1, log: none,
            schedule_render: none, schedule_render_for: invalid, platform_command: invalid,
            render_tree(pointer, count) {
                require(++frames <= 8 && (count >>> 0) <= 262_144);
                if (!frame) {
                    require(count <= 65_536);
                    frame = region(pointer, count).slice();
                }
            },
        },
    };
    if (tool) {
        imports.swift_ffi.async_complete = invalid;
        imports.iso_hot.epoch_millis = invalid;
        imports.iso_hot.schedule_render = invalid;
        imports.iso_hot.render_tree = invalid;
        imports.iso_hot.render_tree_for = invalid;
    }
    for (const item of WebAssembly.Module.imports(module)) {
        require(item.kind === "function" && Object.hasOwn(imports, item.module) &&
                Object.hasOwn(imports[item.module], item.name));
    }
    return imports;
}

function scratch(operation) {
    const pointer = exports.iso_hot_alloc(65_536) >>> 0;
    require(pointer > 0);
    region(pointer, 65_536);
    try { return operation(pointer); }
    finally { exports.iso_hot_free(pointer); }
}

async function start({bytes, snapshot}) {
    require(!exports && snapshot instanceof Uint8Array && snapshot.length <= 65_536);
    preflight(bytes);
    const module = await WebAssembly.compile(bytes);
    const instance = await WebAssembly.instantiate(module, bindings(module));
    exports = instance.exports;
    require(exports.memory instanceof WebAssembly.Memory);
    exports._initialize();
    return scratch(pointer => {
        region(pointer, snapshot.length).set(snapshot);
        const accepted = exports.shaker_editor_load(pointer, snapshot.length);
        // An explicit refusal is different from a trap or malformed tree.
        // Successful panels below must always contain at least one byte.
        if (accepted === 0) return new Uint8Array();
        require(accepted === 1);
        exports.iso_hot_start(380, 260);
        exports.iso_hot_render();
        require(frame?.length && exports.shaker_editor_change(pointer, 16_384) === 0);
        return frame;
    });
}

function activate({id, value}) {
    const key = encoder.encode(id), input = encoder.encode(value);
    require(key.length > 0 && key.length <= 256 && input.length <= 4096);
    return scratch(pointer => {
        region(pointer, key.length).set(key);
        region(pointer + 4096, input.length).set(input);
        exports.iso_hot_event(pointer, key.length, pointer + 4096, input.length);
        const count = exports.shaker_editor_change(pointer, 16_384);
        require(Number.isInteger(count) && count >= 0 && count <= 16_384);
        return region(pointer, count).slice();
    });
}

function decoded(text) {
    if (typeof Uint8Array.fromBase64 === "function") return Uint8Array.fromBase64(text);
    const binary = atob(text);
    const bytes = new Uint8Array(binary.length);
    for (let i = 0; i < binary.length; i++) bytes[i] = binary.charCodeAt(i);
    return bytes;
}

async function transform(data) {
    const limit = 4 + 65_536 + 4_194_304;
    const bytes = decoded(data.module), input = decoded(data.input);
    require(!exports && input.byteLength > 0 && input.byteLength <= limit);
    preflight(bytes, true);
    const module = await WebAssembly.compile(bytes);
    const instance = await WebAssembly.instantiate(module, bindings(module, true));
    exports = instance.exports;
    require(exports.memory instanceof WebAssembly.Memory);
    exports._initialize();
    const pointer = exports.shaker_tool_alloc(limit) >>> 0;
    require(pointer > 0);
    region(pointer, limit).set(input);
    const count = exports.shaker_tool_call(pointer, input.length, limit);
    require(Number.isInteger(count) && count > 0 && count <= limit);
    return region(pointer, count).slice();
}

let phase = "open";
self.onmessage = async ({data}) => {
    try {
        const tool = data.phase === "tool";
        require(phase !== "busy" && (data.phase === phase || (tool && phase === "open")));
        phase = "busy";
        const opening = data.phase === "open";
        const response = tool ? await transform(data) : opening ? await start(data) : activate(data);
        self.postMessage(response, [response.buffer]);
        if (opening) phase = "event";
        else self.close();
    } catch {
        self.postMessage(null);
        self.close();
    }
};
