// Each explicit build gets a private compiler worker. Termination bounds
// Swift execution even if the submitted function never returns.
export function createSceneHost() {
    let pending;
    function cancel() { pending?.("!Build cancelled"); }
    window.addEventListener("pagehide", cancel);
    function build(source) {
        cancel();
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
                timer = setTimeout(() => finish("!Scene compilation timed out"), 120000);
                worker.onerror = event => finish("!" + (event.message || "Scene worker stopped"));
                worker.onmessageerror = () => finish("!Could not read the scene worker response");
                worker.onmessage = ({data}) => {
                    if (data.evaluating) {
                        clearTimeout(timer);
                        timer = setTimeout(() => finish("!Scene evaluation exceeded five seconds"), 5000);
                    } else {
                        finish(data.document || "!" + (data.diagnostics || "Scene build failed"));
                    }
                };
                worker.postMessage({ source, scene: true });
            } catch (error) {
                finish("!" + String(error));
            }
        });
    }
    return { build, cancel };
}
