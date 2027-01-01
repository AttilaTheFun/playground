// Page-owned picker and worker lifetime. Neither file bytes nor a picker
// handle are part of the guest's imports or the project's saved sources.
function encoded(bytes) {
    if (typeof bytes.toBase64 === "function") return bytes.toBase64();
    let result = "";
    for (let offset = 0; offset < bytes.length; offset += 8192) {
        result += String.fromCharCode(...bytes.subarray(offset, offset + 8192));
    }
    return btoa(result);
}

// postMessage copies the complete backing buffer of each view. Give the
// worker only the selected bytes, with no references to shared memory.
function isolated(bytes) {
    return bytes.buffer instanceof ArrayBuffer && bytes.buffer.byteLength === bytes.byteLength
        ? bytes : new Uint8Array(bytes);
}

export function createGuestEditor() {
    let review, active;
    const tools = new Map();

    function owns(job) {
        return job.tool ? tools.get(job.token) === job : active === job;
    }

    function close(job, result = "") {
        if (!job || !owns(job)) return;
        if (job.tool) tools.delete(job.token);
        else active = null;
        clearTimeout(job.timer);
        job.worker.terminate();
        job.finish?.(result);
    }

    function release(id) {
        if (review?.id !== id) return;
        close(active);
        review.cancel?.();
        review = null;
    }

    function choose(id) {
        if (!id || navigator.userActivation?.isActive === false) return false;
        if (review) release(review.id);
        const input = document.createElement("input");
        input.type = "file";
        input.accept = ".wasm";
        input.hidden = true;
        const picked = new Promise(resolve => {
            const finish = file => {
                input.remove();
                resolve(file);
            };
            input.oncancel = () => finish(null);
            input.onchange = () => finish(input.files?.[0]);
        });
        review = {id, picked, cancel: () => input.oncancel()};
        document.body.appendChild(input);
        try {
            if (input.showPicker) input.showPicker();
            else input.click();
            return true;
        } catch {
            release(id);
            return false;
        }
    }

    async function receipt(id) {
        const current = review;
        if (current?.id !== id || !current.picked) return "";
        const picked = current.picked;
        current.picked = null;
        const file = await picked;
        current.cancel = null;
        if (current !== review || !file) return "";
        if (!/\.wasm$/i.test(file.name) || file.size < 8 || file.size > 32 * 1024 * 1024) return "invalid";
        const bytes = new Uint8Array(await file.arrayBuffer());
        if (current !== review || bytes.length !== file.size ||
            ![0, 97, 115, 109, 1, 0, 0, 0].every((v, i) => bytes[i] === v)) return "invalid";
        const digest = new Uint8Array(await crypto.subtle.digest("SHA-256", bytes));
        if (current !== review) return "";
        current.bytes = bytes;
        return JSON.stringify({name: file.name, size: bytes.length,
            digest: Array.from(digest, x => x.toString(16).padStart(2, "0")).join("")});
    }

    // This watchdog lives outside the guest, including during compilation,
    // initialization and callbacks. Idle panels expire with the Swift grant.
    function invoke(job, message, limit) {
        const end = Math.min(job.deadline, performance.now() + 10_000);
        return new Promise(resolve => {
            job.finish = resolve;
            clearTimeout(job.timer);
            job.timer = setTimeout(() => close(job, job.tool ? "!timeout" : ""), Math.max(0, end - performance.now()));
            job.worker.onerror = event => { event.preventDefault(); close(job); };
            job.worker.onmessageerror = () => close(job);
            job.worker.onmessage = ({data}) => {
                if (!owns(job) || performance.now() >= end ||
                    !(data instanceof Uint8Array) || data.length > limit) return close(job);
                job.finish = null;
                clearTimeout(job.timer);
                if (message.phase === "open" && data.length) {
                    job.timer = setTimeout(() => close(job), job.deadline - performance.now());
                } else close(job);
                if (data.length) resolve(encoded(data));
                else resolve(message.phase === "open" ? "!declined" : "unchanged");
            };
            try { job.worker.postMessage(message); }
            catch { close(job); }
        });
    }

    window.addEventListener("pagehide", () => {
        if (review) release(review.id);
        for (const tool of tools.values()) close(tool);
    });
    return {
        choose, receipt, release,
        cancelTool(token) { close(tools.get(token)); },
        async tool(token, module, input, milliseconds) {
            const limit = 4 + 65_536 + 4_194_304;
            if (!token || tools.has(token) || tools.size >= 4 ||
                !Number.isInteger(milliseconds) || milliseconds <= 0 || milliseconds > 10_000 ||
                !(module instanceof Uint8Array) || module.length < 8 || module.length > 32 * 1024 * 1024 ||
                !(input instanceof Uint8Array) || !input.length || input.length > limit) return "";
            const worker = new Worker("./guest_editor_worker.js", {type: "module"});
            const job = {tool: true, token, worker, deadline: performance.now() + milliseconds};
            tools.set(token, job);
            return invoke(job, {phase: "tool", module: isolated(module), input: isolated(input)}, limit);
        },
        cancel(id) { if (review?.id === id) close(active); },
        async open(id, token, snapshot, milliseconds) {
            if (review?.id !== id || !review.bytes || !token || snapshot.length > 87384 ||
                !Number.isInteger(milliseconds) || milliseconds <= 0 || milliseconds > 120000) return "";
            close(active);
            const input = Uint8Array.from(atob(snapshot), c => c.charCodeAt(0));
            const worker = new Worker("./guest_editor_worker.js", {type: "module"});
            active = {token, worker, deadline: performance.now() + milliseconds};
            return invoke(active, {phase: "open", bytes: review.bytes, snapshot: input}, 65_536);
        },
        async activate(token, id, value) {
            if (!active || token !== active.token || active.finish || performance.now() >= active.deadline) return "";
            return invoke(active, {phase: "event", id, value}, 16_384);
        },
    };
}
