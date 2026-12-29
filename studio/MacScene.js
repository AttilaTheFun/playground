// Runs in the isolated page used by the opt-in macOS build. Only the
// trusted bundled module loader executes in the page itself.
(() => {
    let active, candidate, generation = 0;
    const code = new Map();
    function cancel() {
        candidate = null;
        generation++;
        active?.("!Build cancelled");
    }
    function accept() {
        if (!candidate) return;
        code.delete(candidate.source);
        code.set(candidate.source, candidate.compiled);
        if (code.size > 2) code.delete(code.keys().next().value);
        candidate = null;
    }
    function blob(text) {
        return URL.createObjectURL(new Blob([text], { type: "text/javascript" }));
    }
    let runtime;
    function install(driver, builder) {
        // The page has an opaque origin. Keep the trusted runtime in one
        // local worker so no cross-origin module fetches are required.
        const library = driver.replace(/^export /gm, "");
        const reactor = builder.replace(/^import .*toolchain_driver\.js";$/m, "").replace(/^export /gm, "");
        runtime = blob(`
            "use strict";
            ${library}
            ${reactor}
            self.onmessage = async ({ data }) => {
                try {
                    const compiled = data.bytes ? await WebAssembly.compile(data.bytes) : data.compiled;
                    const document = await evaluateScene(compiled, data.values);
                    self.postMessage({ document, compiled });
                } catch (e) { self.postMessage({ error: String(e.message || e) }); }
            };
        `);
    }
    function evaluate(source, base64, values) {
        cancel();
        const token = generation;
        return new Promise(resolve => {
            let worker, timer;
            function finish(result) {
                if (active !== finish) return;
                active = null;
                clearTimeout(timer);
                worker?.terminate();
                resolve(result);
            }
            active = finish;
            timer = setTimeout(() => finish("!Scene evaluation exceeded five seconds"), 5000);
            try {
                const compiled = code.get(source);
                if (!compiled && !base64) return finish("!Scene cache unavailable. Build again.");
                let bytes;
                if (!compiled) {
                    const decoded = atob(base64);
                    bytes = new Uint8Array(decoded.length);
                    for (let i = 0; i < decoded.length; i++) bytes[i] = decoded.charCodeAt(i);
                }
                worker = new Worker(runtime);
                worker.onerror = event => finish("!" + (event.message || "Scene worker failed"));
                worker.onmessageerror = () => finish("!Worker returned an unreadable result");
                worker.onmessage = ({data}) => {
                    if (generation !== token || active !== finish) return;
                    if (data.error || !data.document) return finish("!" + String(data.error || "No scene").slice(0,4096));
                    candidate = { source, compiled: data.compiled };
                    finish(data.document);
                };
                worker.postMessage({ compiled, bytes, values }, bytes ? [bytes.buffer] : []);
            } catch (error) {
                finish("!" + String(error));
            }
        });
    }
    globalThis.sceneHost = { accept, cancel, install, evaluate };
})();
