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
    const service = {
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
            picker.accept = hdr ? ".hdr" : ".shaker,application/json";
            return await new Promise(resolve => {
                picker.oncancel = () => resolve("");
                picker.onchange = async () => {
                    try {
                        const file = picker.files[0];
                        if (!file || file.size > 64*1024*1024) return resolve("!Invalid document");
                        if (!hdr) return resolve(await file.text());
                        const reader = new FileReader();
                        reader.onerror = reader.onabort = () => resolve("!Read error");
                        reader.onload = () => resolve(reader.result.split(",")[1]);
                        reader.readAsDataURL(file);
                    } catch { resolve("!Read error"); }
                };
                picker.click();
            });
        },
        download(kind, encoded) {
            const types = {glb:"model/gltf-binary",png:"image/png",shaker:"application/json"};
            if (!Object.hasOwn(types, kind)) return false;
            const bytes = Uint8Array.fromBase64 ? Uint8Array.fromBase64(encoded) :
                Uint8Array.from(atob(encoded), c => c.charCodeAt(0));
            const url = URL.createObjectURL(new Blob([bytes], {type:types[kind]}));
            const link = document.createElement("a");
            link.href = url;
            link.download = "Scene." + kind;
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
