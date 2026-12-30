import {RadiusHost} from "./RadiusHost.js";

export async function createStudioService(enabled, scenes = null) {
    let hasGPU = false;
    if (new URLSearchParams(location.search).get("viewport") !== "cpu") {
        try { hasGPU = !!(await navigator.gpu?.requestAdapter()); } catch { /* Use software preview. */ }
    }
    const amount = {label: "amount", type: "Float", hasDefault: true};
    const modifiers = {
        version: 1, module: "ShakerScene", receiver: "Node", entry: "finish",
        methods: [
            ...["steel", "oak"].map(name => ({module: "ShakerScene", name})),
            ...["dirty", "wet", "varnished", "rusty", "scratched", "dusty"].map(name => ({
                module: "ShakerScene", name, parameters: [amount]
            })),
            {module: "Physics", name: "physical", parameters: [
                {label: "mass", type: "Float"}, {label: "bounce", type: "Float", hasDefault: true},
                {label: "friction", type: "Float", hasDefault: true}
            ]},
            {module: "Destruction", name: "destructible", parameters: [
                {label: "energy", type: "Float", hasDefault: true},
                {label: "health", type: "Float", hasDefault: true},
                {label: "pieces", type: "Int", hasDefault: true}
            ]}
        ]
    };

    let evaluator, compiler;
    const programs = new Map();
    async function loadCompiler() {
        if (!enabled) throw Error("Compiler disabled");
        const api = await import("./compiler/compiler.js");
        if (!compiler) {
            compiler = new api.FTLSCompiler();
            evaluator = new RadiusHost(compiler);
        }
        return api;
    }
    function warnBeforeClosing(event) {
        event.preventDefault();
        event.returnValue = true;
    }
    // Isomer 0.82.1 accepts Slider.onEditingChanged but does not call it.
    // Give each press a distinct undo group, including asynchronous edits.
    let gesture = 0;
    window.addEventListener("pointerdown", () => { gesture++; }, true);
    window.addEventListener("keydown", event => { if (!event.repeat) gesture++; }, true);
    const mode = document.documentElement.dataset.player;
    const viewer = mode === "published" || mode === "preview";
    let audio;
    async function load(path, limit) {
        const response = await fetch(path, {credentials:"omit", redirect:"error"});
        if (!response.ok || Number(response.headers.get("content-length")) > limit) throw Error("Cannot load " + path);
        const data = await response.blob();
        if (data.size > limit) throw Error("File too large");
        return data;
    }
    let snowInput, snowEvents = [];
    function snowActive(value) {
        snowInput?.abort();
        snowInput = null;
        snowEvents = [];
        if (!value || viewer) return false;
        snowInput = new AbortController();
        const {signal} = snowInput;
        // Scope gesture handling to the game. Source listings keep their ordinary
        // scrolling and text selection, as does the surrounding Shaker window.
        const style = document.createElement("style");
        style.textContent = `[data-testid="snowshift-game"], [data-testid="snowshift-game"] * {
            touch-action: none !important;
            user-select: none !important;
            -webkit-user-select: none !important;
            -webkit-touch-callout: none;
        }`;
        document.head.appendChild(style);
        signal.addEventListener("abort", () => style.remove(), {once: true});
        const keys = new Set(["KeyA", "KeyD", "KeyW", "KeyS", "KeyP", "KeyR",
            "KeyJ", "KeyK", "KeyL", "Space", "ArrowLeft", "ArrowRight", "ArrowUp", "ArrowDown"]);
        const interrupt = () => { snowEvents = ["pause"]; };
        const key = event => {
            if (!keys.has(event.code) || event.isComposing) return;
            if (event.type === "keydown" && (event.metaKey || event.altKey || event.ctrlKey)) return;
            if (event.target.closest?.("input,textarea,[contenteditable=true]")) return;
            event.preventDefault();
            if (event.repeat) return;
            if (snowEvents.length >= 128) return interrupt();
            snowEvents.push((event.type === "keydown" ? "+" : "-") + event.code);
        };
        function resume() {
            try {
                audio ??= new AudioContext();
                if (audio.state === "suspended") audio.resume().catch(() => {});
            } catch { /* Audio is optional. */ }
        }
        window.addEventListener("keydown", key, {signal});
        window.addEventListener("keyup", key, {signal});
        window.addEventListener("pointerdown", resume, {signal});
        window.addEventListener("keydown", resume, {signal});
        window.addEventListener("pointercancel", event => {
            if (event.target.closest?.('[data-testid="snowshift-game"]')) interrupt();
        }, {signal});
        window.addEventListener("blur", interrupt, {signal});
        document.addEventListener("visibilitychange", interrupt, {signal});
        return true;
    }
    const service = {
        snowActive,
        snowEvents() { const events = snowEvents.join(" "); snowEvents = []; return events; },
        snowSound(samples, rate) {
            if (!snowInput || audio?.state !== "running") return false;
            try {
                const pcm = atob(samples);
                const buffer = audio.createBuffer(1, pcm.length / 2, rate);
                const out = buffer.getChannelData(0);
                for (let i = 0; i < out.length; i++) {
                    const word = pcm.charCodeAt(2*i) | (pcm.charCodeAt(2*i+1) << 8);
                    out[i] = (word << 16 >> 16) / 32768;
                }
                const source = audio.createBufferSource();
                source.buffer = buffer;
                source.connect(audio.destination);
                source.start();
                return true;
            } catch { return false; }
        },
        viewerMode() { return viewer ? mode : ""; },
        async presentation() {
            if (mode === "published") return (await load("./scene.json", 64 * 1024 * 1024)).text();
            // Links can only select built-ins. No source, remote files or URL-driven code.
            const q = new URLSearchParams(location.search);
            return JSON.stringify({scene:q.get("scene") || "watch", frame:q.get("frame"),
                tap:q.get("tap"), sound:q.get("sound") === "1"});
        },
        async playerArchive() {
            const data = await load(mode === "studio" ? "./player.zip" : "../view/player.zip", 32 * 1024 * 1024);
            return new Promise((resolve, reject) => {
                const reader = new FileReader();
                reader.onerror = reader.onabort = () => reject(Error("Cannot read player"));
                reader.onload = () => resolve(reader.result.split(",")[1]);
                reader.readAsDataURL(data);
            });
        },
        tapSound() {
            try {
                audio ??= new AudioContext();
                if (audio.state === "suspended") audio.resume().catch(() => {});
                // A short, non-musical contact sound, created only after a user tap.
                const n = Math.floor(audio.sampleRate * 0.045);
                const samples = audio.createBuffer(1, n, audio.sampleRate);
                const channel = samples.getChannelData(0);
                for (let i=0; i<n; i++) channel[i] = 0.11 * (2*Math.random()-1) * Math.exp(-7*i/n);
                const source = audio.createBufferSource();
                source.buffer = samples;
                source.connect(audio.destination);
                source.start();
                return true;
            } catch { return false; }
        },
        gestureID() { return gesture; },
        available() { return enabled; },
        sceneCompiler() { return scenes !== null; },
        sceneReady(source) { return scenes?.has(source) ?? false; },
        forgetScenes() { scenes?.clear(); return true; },
        async buildScene(source, values, reuse) {
            if (!scenes) return "!Scene compiler disabled";
            return scenes.build(source, values, reuse);
        },
        acceptScene() { return scenes?.accept() ?? false; },
        cancelScene() { scenes?.cancel(); return true; },
        supportsMetal() { return hasGPU; },
        unsaved(value) {
            if (value) window.addEventListener("beforeunload", warnBeforeClosing);
            else window.removeEventListener("beforeunload", warnBeforeClosing);
            return true;
        },
        async pickDocument(hdr) {
            const picker = document.createElement("input");
            picker.type = "file";
            picker.accept = hdr ? ".hdr" : ".shaker,.glb,.stl,application/json";
            return await new Promise(resolve => {
                picker.oncancel = () => resolve("");
                picker.onchange = async () => {
                    try {
                        const file = picker.files[0];
                        if (!file || file.size > 64*1024*1024) return resolve("!Invalid document");
                        const kind = file.name.split(".").pop().toLowerCase();
                        if (!hdr && !["glb","stl"].includes(kind)) return resolve(await file.text());
                        const reader = new FileReader();
                        reader.onerror = reader.onabort = () => resolve("!Read error");
                        reader.onload = () => resolve((hdr ? "" : kind + ":") + reader.result.split(",")[1]);
                        reader.readAsDataURL(file);
                    } catch { resolve("!Read error"); }
                };
                picker.click();
            });
        },
        download(kind, name, encoded) {
            const types = {zip:"application/zip",glb:"model/gltf-binary",png:"image/png",shaker:"application/json"};
            if (!Object.hasOwn(types, kind)) return false;
            const bytes = Uint8Array.fromBase64 ? Uint8Array.fromBase64(encoded) :
                Uint8Array.from(atob(encoded), c => c.charCodeAt(0));
            const url = URL.createObjectURL(new Blob([bytes], {type:types[kind]}));
            const link = document.createElement("a");
            link.href = url;
            link.download = name + "." + kind;
            link.click();
            setTimeout(() => URL.revokeObjectURL(url), 60000);
            return true;
        },
        async finish(source, weight, weathering) {
            try {
                if (source.length > 65536) throw Error("Source exceeds 64K");
                const api = await loadCompiler();
                if (!api.prepareModifiers) throw Error("Compiler lacks modifier inputs");
                let program = programs.get(source);
                if (!program) {
                    // Only the compiler decides whether a signature is valid.
                    // Try the two supported ABIs, keeping the most useful diagnostic.
                    const inputs = {...modifiers,version:2,floatInputs:["weight","weathering"]};
                    const dynamic = source.includes("weathering");
                    try {
                        program = await api.prepareModifiers(compiler, source, dynamic ? inputs : modifiers);
                    } catch (first) {
                        try { program = await api.prepareModifiers(compiler, source, dynamic ? modifiers : inputs); }
                        catch { throw first; }
                    }
                    programs.set(source, program);
                    if (programs.size > 8) programs.delete(programs.keys().next().value);
                }
                return JSON.stringify(program.evaluate({weight, weathering}));
            } catch (error) {
                return "!" + (error.message || String(error));
            }
        },
        async sample(payload) {
            try {
                await loadCompiler();
                return JSON.stringify(await evaluator.sample(JSON.parse(payload)));
            } catch (error) {
                return "!" + (error.message || String(error));
            }
        }
    };
    window.addEventListener("pagehide", () => { evaluator?.close(); evaluator = null; compiler = null; programs.clear(); });
    return service;
}
