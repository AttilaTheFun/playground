// Each explicit build gets a private compiler worker. Termination bounds
// Swift execution even if the submitted function never returns.
export function createSceneHost() {
    let pending;
    const compiled = new Map();
    function cancel() { pending?.("!Build cancelled"); }
    function clear() { cancel(); compiled.clear(); }
    window.addEventListener("pagehide", clear);
    function build(source, values = "{}", reuse = false) {
        cancel();
        const code = compiled.get(source);
        if (reuse && !code) return Promise.resolve("!Build this source to enable inputs");
        return new Promise(resolve => {
            let timer, worker;
            function finish(value) {
                if (pending !== finish) return;
                pending = null;
                clearTimeout(timer);
                worker?.terminate();
                resolve(value);
            }
            pending = finish;
            try {
                worker = new Worker("./compiler_worker.js", { type: "module" });
                const timeout = () => finish("!Scene evaluation exceeded five seconds");
                timer = code ? setTimeout(timeout, 5000) : setTimeout(() => finish("!Scene compilation timed out"), 120000);
                worker.onerror = event => finish("!" + (event.message || "Scene worker stopped"));
                worker.onmessageerror = () => finish("!Could not read the scene worker response");
                worker.onmessage = ({data}) => {
                    if (data.evaluating) {
                        clearTimeout(timer);
                        timer = setTimeout(timeout, 5000);
                    } else {
                        if (data.document && data.code) {
                            // Keep the last two generations for undo. Store the
                            // immutable code only, never a mutable Wasm instance.
                            compiled.set(source, data.code);
                            if (compiled.size > 2) compiled.delete(compiled.keys().next().value);
                        }
                        finish(data.document || "!" + (data.diagnostics || "Scene build failed"));
                    }
                };
                worker.postMessage({ source, scene: true, code, values });
            } catch (error) {
                finish("!" + String(error));
            }
        });
    }
    return { build, cancel, clear, has: source => compiled.has(source) };
}
