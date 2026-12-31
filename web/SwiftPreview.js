// Web APIs for Swift editors: an isolated compiler, import-free scalar
// WebAssembly instances, and an optional read-only handle to one Swift file.
// The Swift owner publishes a candidate and decides what each sample means.
const contract = Uint8Array.of(
    0, 97, 115, 109, 1, 0, 0, 0,
    1, 9, 1, 96, 4, 125, 125, 125, 125, 1, 125,
    2, 9, 1, 3, 101, 110, 118, 1, 102, 0, 0
);

export function swiftPreview(download, editorPreview = null) {
    const notices = [];
    const tracing = new URL(location.href).searchParams.has("traceEdits");
    const mark = (kind, detail) => {
        if (tracing && performance.getEntriesByName("Shaker." + kind).length < 256) {
            performance.mark("Shaker." + kind, {detail});
        }
    };
    const send = (event, token = "", value = "") => {
        if (notices.length >= 32) notices.shift();
        notices.push(JSON.stringify({event,token,value}));
    };
    const file = localFile(send);
    const editor = document.head.querySelector('meta[name="shaker-editor"][content="../app/"]')?.content;
    const canOpenShaker = () => window.top === window &&
        (location.protocol === "https:" || location.protocol === "http:") &&
        !!editor;
    const version = new URL(import.meta.url).search;
    let catalog, compiler, signature, latest;
    let prepared, active, previous;
    const functions = new Map();
    const clip = message => String(message || "No diagnostic").slice(0, 500);
    function trim() {
        for (const id of functions.keys()) {
            if (id !== active && id !== previous && id !== prepared) functions.delete(id);
        }
    }

    async function build(source, name, token) {
        const start = performance.now();
        let timer;
        try {
            if (!compiler || compiler.closed) {
                const {FTLSCompiler} = await import("./compiler.js");
                if (latest !== token) return;
                compiler = new FTLSCompiler(new URL("./worker.js" + version, import.meta.url));
            }
            const worker = compiler;
            const entry = {name, parameters: Array(4).fill("Float"), result:"Float"};
            // The deadline also covers loading the compiler on a cold link.
            timer = setTimeout(() => {
                if (latest === token) worker.close(Error("The compiler took too long. Try again."));
            }, 25000);
            const {wasm, diagnostic} = await worker.compile(source, {entry, fuel:512, fuelPerCall:true});
            if (latest !== token) return;
            if (!wasm) throw Error(diagnostic || "The edit did not compile.");
            const module = await WebAssembly.compile(wasm);
            if (latest !== token) return;
            const exports = WebAssembly.Module.exports(module);
            if (WebAssembly.Module.imports(module).length || exports.length !== 1 ||
                exports[0].kind !== "function" || exports[0].name !== name) {
                throw Error("Expected a single standalone function.");
            }
            const f = new WebAssembly.Instance(module).exports[name];
            signature ||= new WebAssembly.Module(contract);
            new WebAssembly.Instance(signature, {env:{f}});
            functions.set(token, f);
            prepared = token;
            trim();
            send("built", token, (performance.now() - start).toFixed(1));
        } catch (error) {
            if (latest === token) send("error", token, clip(error.message));
        } finally {
            clearTimeout(timer);
        }
    }

    return {
        ...file,
        traceEdits() { return tracing; },
        markEdit(stage, detail) {
            try { mark(stage, JSON.parse(detail)); return true; } catch { return false; }
        },
        // Deliver an edit or invalidation ahead of any pending compiler reply.
        isEditorPreview() { return !!editorPreview; },
        reportEditor(token, text) { return editorPreview?.report(token, text) ?? false; },
        previewEvent() { return editorPreview?.next() || notices.shift() || ""; },
        sourceCatalog() { return catalog || ""; },
        requestSources() {
            if (catalog) send("sources");
            else fetch("./assets/OrbitSource.json" + version).then(async response => {
                if (!response.ok) throw Error();
                const text = await response.text();
                if (text.length > 2000000) throw Error();
                catalog = text;
                send("sources");
            }).catch(() => send("unavailable"));
            return true;
        },
        buildFunction(source, name, token) {
            if (source.length > 8192 || !name || !token) return false;
            latest = token;
            mark("compile", {token});
            prepared = undefined;
            trim();
            build(source, name, token);
            return true;
        },
        useFunction(token) {
            if (token && !functions.has(token)) return false;
            if (token !== active) {
                previous = token === previous ? undefined : active;
                active = token;
            }
            prepared = undefined;
            latest = undefined;
            trim();
            return true;
        },
        evaluateFunction(token, a, b, c, d) {
            try { return functions.get(token)(a, b, c, d); }
            catch { return 1e30; }
        },
        linkFragment() {
            if (location.hash.length <= 16384) return location.hash;
            return location.hash.startsWith("#take") ? "#take" : "#invalid";
        },
        copyFragment(fragment) {
            if (!fragment.startsWith("#") || fragment.length > 16384) return "";
            const url = new URL(location.href);
            url.search = "";
            url.hash = fragment;
            try {
                navigator.clipboard.writeText(url.href).then(() => send("copied"),
                    () => send("manual", "", url.href));
            } catch { send("manual", "", url.href); }
            return url.href;
        },
        canOpenShaker,
        openShaker(fragment) {
            if (!canOpenShaker() || fragment.length > 16384 ||
                !/^#orbit[12]\.[A-Za-z0-9_-]+={0,2}$/.test(fragment)) return false;
            try {
                const url = new URL(editor, location.href);
                url.hash = fragment;
                // With noopener the return value is null even when the tab opens.
                window.open(url.href, "_blank", "noopener,noreferrer");
                return true;
            } catch { return false; }
        },
        downloadPackage(value, name) {
            try {
                const text = atob(value);
                const buffer = new Uint8Array(text.length);
                for (let i = 0; i < text.length; ++i) buffer[i] = text.charCodeAt(i);
                return download(new Blob([buffer],{type:"application/zip"}), name);
            } catch { return false; }
        }
    };
}

function localFile(send) {
    let session = "", expected, handle, timer, original, watching = false;
    function stop() {
        session = "";
        clearTimeout(timer);
        watching = false;
        original = handle = undefined;
    }
    function fail(id, message) {
        if (id !== session) return;
        stop();
        send("fileError", id, message);
    }
    async function read(id) {
        try {
            const file = await handle.getFile();
            if (!session || id !== session) return;
            if (file.name !== expected || file.size > 8192) {
                return fail(id, "Choose " + expected + " up to 8 KB.");
            }
            const text = new TextDecoder("utf-8",{fatal:true}).decode(await file.arrayBuffer());
            if (!session || id !== session) return;
            if (text !== original) {
                original = text;
                send(watching ? "change" : "offer", id, text);
            }
            if (watching) timer = setTimeout(() => read(id), 180);
        } catch {
            fail(id, "File unavailable. Reconnect to watch it again.");
        }
    }
    async function receive(id, item) {
        try {
            const next = await item;
            if (!id || session !== id || handle) return;
            if (next?.kind !== "file" || next.name !== expected) return fail(id, "Choose only " + expected + ".");
            handle = next;
            await read(id);
        } catch (error) {
            fail(id, error.name === "AbortError" ? "Canceled" : "Could not read this file.");
        }
    }
    window.addEventListener("dragover", event => {
        if (session && !handle) event.preventDefault();
    }, true);
    window.addEventListener("drop", event => {
        if (!session || handle) return;
        event.preventDefault();
        event.stopImmediatePropagation();
        const items = event.dataTransfer?.items;
        if (items?.length !== 1 || !items[0].getAsFileSystemHandle) {
            return fail(session, "Drop one Swift file from a supported desktop browser.");
        }
        receive(session, items[0].getAsFileSystemHandle());
    }, true);
    window.addEventListener("pagehide", () => {
        if (session) fail(session, "File disconnected.");
    });
    return {
        canLinkFile() { return !!window.showOpenFilePicker || !!window.DataTransferItem?.prototype.getAsFileSystemHandle; },
        fileAction(action, name, token) {
            switch (action) {
            case "stop": stop(); return true;
            case "arm":
                stop();
                expected = name;
                session = token;
                return true;
            case "pick":
                if (session !== token || !window.showOpenFilePicker || handle) return false;
                try {
                    const pending = window.showOpenFilePicker({multiple:false, types:[
                        {description:"Swift", accept:{"text/plain":[".swift"]}}
                    ]});
                    receive(token, pending.then(items => items[0]));
                    return true;
                } catch { return false; }
            case "watch":
                if (session !== token || !handle || watching) return false;
                watching = true;
                read(token);
                return true;
            default: return false;
            }
        }
    };
}
