// The compiled command is held separately from SwiftUI's last build. The
// Swift presentation gets one opaque run ID, never the worker or its bytes.
export function commandService(ask, release, useFTLS) {
    let current;
    const stopped = JSON.stringify([{ failure: "Command stopped." }]);
    const interactive = typeof WebAssembly.Suspending === "function"
        && typeof WebAssembly.promising === "function";

    function send(session, event) {
        if (session !== current) return;
        session.events.push(event);
        if (session.wake) session.wake();
    }

    function discard() {
        if (!current) return;
        current.worker?.terminate();
        current.wake?.();
        current = undefined;
    }

    addEventListener("pagehide", discard);

    return {
        async compileCommand(id, commandMain, sources) {
            if (useFTLS) return "Remove ?compiler=ftls to run commands with the standard Swift compiler.";
            const target = JSON.parse(sources);
            const result = await ask({ commandMain, target, scope: "local" });
            release();
            if (result.unavailable) return "The Swift compiler couldn’t load. Check your connection and try again.";
            if (!result.ok) return result.diagnostics || "Command build failed.";
            discard();
            const resources = target.modules?.map(item => item.resources) ?? [];
            current = { id, wasm: result.wasm, resources, events: [] };
            return "";
        },
        interactiveCommands() { return interactive; },
        startCommand(id, title, input) {
            const session = current;
            if (session?.id !== id || !session.wasm || input.length > 65_536) return false;
            try {
                const worker = new Worker("./terminal_worker.js", { type: "module" });
                session.worker = worker;
                worker.onmessage = ({ data }) => {
                    if (session !== current) return;
                    session.waiting = !!data.waiting;
                    send(session, data);
                };
                worker.onmessageerror = worker.onerror = event => {
                    event.preventDefault();
                    send(session, { failure: "The command worker closed unexpectedly." });
                };
                worker.postMessage({ wasm: session.wasm, resources: session.resources, title, input, interactive }, [session.wasm.buffer]);
                session.wasm = undefined;
                return true;
            } catch {
                discard();
                return false;
            }
        },
        async nextCommandEvent(id) {
            const session = current;
            if (session?.id !== id) return stopped;
            if (!session.events.length) await new Promise(resolve => { session.wake = resolve; });
            session.wake = undefined;
            // Coalesce writes to avoid re-laying out a terminal per byte.
            if (session === current) await new Promise(resolve => setTimeout(resolve, 16));
            if (session !== current) return stopped;
            const events = session.events;
            session.events = [];
            return JSON.stringify(events);
        },
        commandInput(id, line, eof) {
            if (current?.id !== id || !current.waiting || line.length > 65_536) return false;
            current.waiting = false;
            current.worker.postMessage({ line, eof });
            return true;
        },
        stopCommand(id) {
            if (current?.id === id) discard();
        },
    };
}
