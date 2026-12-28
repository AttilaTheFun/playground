// The compiler, provided by the host, runs in a worker. Its entry contract
// checks the Swift types. This tiny module independently checks the Wasm
// function type on linking, including f32 vs f64 which JS arity cannot tell.
//
// (module (import "env" "f" (func (param f32 f32 f32 f32) (result f32))))
const signature = new WebAssembly.Module(Uint8Array.of(
    0, 97, 115, 109, 1, 0, 0, 0,
    1, 9, 1, 96, 4, 125, 125, 125, 125, 1, 125,
    2, 9, 1, 3, 101, 110, 118, 1, 102, 0, 0
));

const entry = {name: "radiusV1", parameters: Array(4).fill("Float"), result: "Float"};

// Use only with a compiler that instruments every function entry and loop
// header. A new instance resets the bounded budget for each inspector edit.
export class RadiusHost {
    #compiler;
    #modules = new Map();
    constructor(compiler) { this.#compiler = compiler; }
    async #compile(source) {
        const {wasm, diagnostic} = await this.#compiler.compile(source, {entry, fuel: 4096});
        if (!wasm) throw Error(diagnostic || "No compiled function");
        const module = await WebAssembly.compile(wasm);
        const exports = WebAssembly.Module.exports(module);
        if (WebAssembly.Module.imports(module).length ||
            exports.length !== 1 || exports[0].name !== entry.name || exports[0].kind !== "function") {
            throw Error("Expected one standalone radiusV1 function");
        }
        return module;
    }
    async sample({source, rings, base, neck, bulge}) {
        if (typeof source !== "string" || source.length > 65536 ||
            !Number.isInteger(rings) || rings < 2 || rings > 512 ||
            ![base, neck, bulge].every(Number.isFinite)) throw Error("Invalid profile request");
        let task = this.#modules.get(source);
        if (!task) {
            task = this.#compile(source);
            this.#modules.set(source, task);
            if (this.#modules.size > 3) this.#modules.delete(this.#modules.keys().next().value);
        }
        try {
            const instance = await WebAssembly.instantiate(await task);
            const f = instance.exports.radiusV1;
            new WebAssembly.Instance(signature, {env: {f}});
            const samples = [];
            for (let index = 0; index <= rings; index++) {
                const r = f(index / rings, base, neck, bulge);
                if (!Number.isFinite(r) || r <= 0 || r > 32) throw Error("Invalid radius at ring " + index);
                samples.push(r);
            }
            return samples;
        } catch (error) {
            if (this.#modules.get(source) === task) this.#modules.delete(source);
            throw error;
        }
    }
    close() {
        this.#modules.clear();
        this.#compiler.close();
    }
}
