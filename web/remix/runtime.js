// Only the host supplies executable JavaScript. User Swift and render data
// cross the opaque frame boundary as structured messages on a private port.
const sourceLimit = 65536;

const fetchOptions = {credentials:"omit", referrerPolicy:"no-referrer", redirect:"error"};

export async function asset(name) {
    if (document.documentElement.dataset.runtime==="offline")
        return new Response(globalThis.shakerFile(name));
    return fetch("./"+name,fetchOptions);
}

export async function compilerPin() {
    const pin = await asset("ftls.json");
    if (!pin.ok) throw Error("Could not load FTLS");
    const value = await pin.json();
    if (!/^[a-f0-9]{64}$/.test(value.reactorSHA256)) throw Error("Invalid FTLS pin");
    return value;
}

// A bad HTTP response can remain in the browser cache after the host
// recovers. Only bypass that entry on a new, explicit attempt.
const failedCompiler = new Set();
export async function loadCompiler(mode = document.documentElement.dataset.runtime, pin = compilerPin()) {
    const options = failedCompiler.has(mode) ? {...fetchOptions, cache:"reload"} : fetchOptions;
    const bytesRequest = mode === "pages"
        ? pin.then(p => fetch("https://attilathefun.github.io/shaker/runtime/ftls/"+p.reactorSHA256+"/ftls.wasm",options))
        : mode === "offline" ? asset("ftls.wasm") : fetch("./ftls.wasm",options);
    const [{reactorSHA256:compilerHash}, response] = await Promise.all([pin,bytesRequest]);
    if (!response.ok) {
        failedCompiler.add(mode);
        throw Error("Could not load FTLS");
    }
    const bytes = await response.arrayBuffer();
    const hash = await crypto.subtle.digest("SHA-256", bytes);
    if (Array.from(new Uint8Array(hash), v => v.toString(16).padStart(2,"0")).join("") !== compilerHash) {
        if (mode === "offline") throw Error("FTLS version mismatch. Open a new offline copy.");
        failedCompiler.add(mode);
        throw Error("FTLS version mismatch. Choose Remix, then Run to download the compiler again.");
    }
    failedCompiler.delete(mode);
    return bytes;
}

// The compiler has a private WASI reactor. No stdin, files or networking.
// Both fresh downloads and HTTP cache hits have the same verified bytes.
function compileWorker() {
    let reactor, output;
    const view = () => new DataView(reactor.memory.buffer);
    function empty(count, size) {
        view().setUint32(count, 0, true);
        view().setUint32(size, 0, true);
        return 0;
    }
    const denied = () => 8;
    const wasi = {
        args_get: () => 0, args_sizes_get: empty, environ_get: () => 0, environ_sizes_get: empty,
        fd_close: denied, fd_fdstat_get: denied, fd_prestat_get: denied,
        fd_prestat_dir_name: denied, fd_read: denied, fd_seek: denied, path_open: denied,
        fd_write: denied, poll_oneoff: () => 52,
        proc_exit(code) { throw Error("FTLS stopped (" + code + ")"); },
        clock_time_get(clock, precision, ptr) {
            const ms = clock === 0 ? Date.now() : performance.now();
            view().setBigUint64(ptr, BigInt(Math.floor(ms * 1e6)), true);
            return 0;
        },
        clock_res_get(clock, ptr) { view().setBigUint64(ptr, 1000000n, true); return 0; },
        random_get(ptr, length) {
            crypto.getRandomValues(new Uint8Array(reactor.memory.buffer, ptr, length));
            return 0;
        }
    };
    self.onmessage = async ({data}) => {
        try {
            if (data.bytes) {
                const result = await WebAssembly.instantiate(data.bytes, {
                    wasi_snapshot_preview1:wasi,
                    ftls: {output(ptr, size) {
                        if (size < 1 || size > 524288) throw Error("Compiler output exceeds the player limit");
                        output = new Uint8Array(reactor.memory.buffer, ptr, size).slice();
                    }}
                });
                reactor = result.instance.exports;
                reactor._initialize();
                postMessage({ready:true});
                return;
            }
            const start = performance.now();
            const encoder = new TextEncoder();
            const source = encoder.encode(data.source);
            // Three leading NULs request FTLS per-call metering.
            const entry = data.screen ? new Uint8Array() : encoder.encode("\0\0\0shakerV1\0Float");
            const ptr = reactor.ftls_alloc(source.length + entry.length);
            new Uint8Array(reactor.memory.buffer, ptr, source.length).set(source);
            new Uint8Array(reactor.memory.buffer, ptr + source.length, entry.length).set(entry);
            output = null;
            const code = reactor.ftls_compile(ptr, source.length, data.screen ? -3 : entry.length, 512);
            if (!output) throw Error("No compiler result");
            if (code) postMessage({error:new TextDecoder().decode(output).slice(0,2048)});
            else postMessage({wasm:output, ms:performance.now()-start}, [output.buffer]);
        } catch (e) { postMessage({fatal:e.message}); }
    };
}

// Each project receives numeric inputs only. Keep its state outside the
// guest. FTLS resets fuel on every exported call.
export function gameWorker() {
    let guest;
    function checkSections(bytes) {
        let pos = 8;
        while (pos < bytes.length) {
            const section = bytes[pos++];
            // FTLS scalar output needs types, functions, a fuel global, exports and code.
            if (![1,3,6,7,10].includes(section)) throw Error("Unsupported module section");
            let n = 0, shift = 0, b;
            do {
                if (pos >= bytes.length || shift > 28) throw Error("Invalid section length");
                b = bytes[pos++];
                n += (b & 127) * 2**shift;
                shift += 7;
            } while (b & 128);
            pos += n;
        }
        if (pos !== bytes.length) throw Error("Incomplete module");
    }
    self.onmessage = ({data}) => {
        try {
            if (data.wasm) {
                checkSections(data.wasm);
                const module = new WebAssembly.Module(data.wasm);
                if (WebAssembly.Module.imports(module).length) throw Error("Guest imports disabled");
                guest = new WebAssembly.Instance(module, {}).exports;
            }
            if (guest.shakerV1() !== 1) throw Error("Incompatible Shaker player version");
            const state = guest.step(...data.state, data.dt, data.x, data.down);
            if (!Array.isArray(state) || state.length !== 8 || !state.every(Number.isFinite))
                throw Error("Invalid state");
            const marks = [];
            for (let i=0; i<=512; i++) {
                const mark = guest.draw(...state, i);
                if (!Array.isArray(mark) || mark.length !== 8) throw Error("Invalid drawing");
                if (mark[0] === 0) {
                    const frame = new Float32Array(marks);
                    postMessage({state, frame}, [frame.buffer]);
                    return;
                }
                marks.push(...mark);
            }
            throw Error("Too many drawing commands");
        } catch (e) {
            const message = e instanceof WebAssembly.RuntimeError
                ? "Swift trapped or exceeded its work limit. Reduce loops and nested calls (512 steps per call)."
                : e.message;
            postMessage({error:message});
        }
    };
}

function sandbox() {
    addEventListener("message", event => {
        if (event.source !== parent || event.ports.length !== 1) return;
        const port = event.ports[0];
        const url = URL.createObjectURL(new Blob([event.data], {type:"text/javascript"}));
        const worker = new Worker(url);
        URL.revokeObjectURL(url);
        worker.onerror = () => port.postMessage({fatal:"The isolated Swift worker stopped or is unsupported in this browser."});
        worker.onmessage = e => port.postMessage(e.data);
        port.onmessage = e => worker.postMessage(e.data, e.data.bytes instanceof ArrayBuffer ? [e.data.bytes] : []);
        port.postMessage({connected:true});
    }, {once:true});
}

function channel(program) {
    const frame = document.createElement("iframe");
    frame.hidden = true;
    frame.setAttribute("sandbox","allow-scripts");
    const {port1, port2} = new MessageChannel();
    const csp = "default-src 'none'; script-src 'unsafe-inline' 'wasm-unsafe-eval' blob:; worker-src blob:; base-uri 'none'; form-action 'none'";
    frame.srcdoc = '<!doctype html><meta http-equiv="Content-Security-Policy" content="'+csp+'"><script>('
        + sandbox.toString() + ')()</script>';
    frame.onload = () => frame.contentWindow.postMessage("("+program.toString()+")()", "*", [port2]);
    document.body.append(frame);
    let pending, closed = false;
    function close() {
        closed = true;
        frame.remove();
        port1.close();
        if (pending) pending.reject(Error("Worker closed"));
    }
    function exchange(message, timeout) {
        return new Promise((resolve,reject) => {
            if (closed || pending) return reject(Error("Worker unavailable"));
            const timer = setTimeout(() => {
                reject(Error("The isolated Swift worker timed out. Check browser support for sandboxed workers and Wasm."));
                close();
            }, timeout);
            pending = {reject:e => {clearTimeout(timer); reject(e)}};
            port1.onmessage = ({data}) => {
                clearTimeout(timer);
                pending = null;
                if (data.fatal) { close(); reject(Error(data.fatal)); }
                else if (data.error) {
                    const error=Error(String(data.error).slice(0,2048));
                    error.canReset=data.canReset===true;
                    reject(error);
                }
                else resolve(data);
            };
            // Move the verified reactor to the compiler without two full copies.
            if (message) port1.postMessage(message, message.bytes instanceof ArrayBuffer ? [message.bytes] : []);
        });
    }
    const connected = exchange(null, 5000);
    return {close, ready:connected, get closed(){return closed}, async send(message, timeout) {
        await connected;
        return exchange(message,timeout);
    }};
}

export function validateFrame({state,frame}) {
    if (!Array.isArray(state) || state.length !== 8 ||
        !state.every(x=>Number.isFinite(x) && Math.abs(x)<=1e7) ||
        ![0,1,2].includes(state[0]) || !Number.isInteger(state[1]) || state[1]<0 ||
        !(frame instanceof Float32Array) || frame.length>4096 || frame.length%8)
        throw Error("Invalid game frame");
    for (let i=0;i<frame.length;i+=8) {
        if (![1,2,3].includes(frame[i]) || !Number.isInteger(frame[i+1]) || frame[i+1]<0 || frame[i+1]>0xffffff)
            throw Error("Invalid shape");
        for (let j=2;j<8;j++) if (!(Math.abs(frame[i+j])<=8192)) throw Error("Invalid coordinate");
        if (frame[i]===2 && (frame[i+4]<0 || frame[i+5]<0)) throw Error("Invalid radius");
    }
    return {state, frame};
}

export class Player {
    #compiler;
    #initializing;
    #active;
    #program;
    #spare;
    #generation = 0;
    #snapshot;
    #state = Array(8).fill(0);
    #pending;
    #building = false;

    // Prepare only trusted worker code. No Swift, Wasm or state is sent
    // before Run, and no worker ever hosts two revisions. Keep this one
    // empty frame for the edit. Detaching it can clear Safari's Undo stack.
    prepareEdit() {
        if (!this.#active || this.#active.closed) return;
        if (!this.#spare) {
            const spare = this.#spare = channel(this.#program);
            spare.ready.catch(() => {
                if (this.#spare === spare) this.cancelEdit();
            });
        }
    }

    cancelEdit() {
        this.#spare?.close();
        this.#spare = undefined;
    }

    close() {
        this.cancelEdit();
        ++this.#generation;
        this.#building = false;
        this.#active?.close();
        this.#compiler?.close();
        this.#active = this.#compiler = this.#snapshot = undefined;
        this.#state = Array(8).fill(0);
    }

    // Only trusted compiler bytes go to the fresh frame. A review may
    // finish before initialization does, so Run joins the same request.
    prepareCompiler() {
        if (this.#compiler && !this.#compiler.closed) return this.#initializing;
        const compiler = this.#compiler = channel(compileWorker);
        this.#initializing = Promise.all([loadCompiler(),compiler.ready])
            .then(([bytes]) => compiler.send({bytes}, 10000))
            .catch(error => {
                compiler.close();
                throw error;
            });
        return this.#initializing;
    }

    async build(source,options) {
        const id = ++this.#generation;
        this.#building = true;
        try {
            return await this.#replace(id,source,options);
        } finally {
            if (id === this.#generation) this.#building = false;
        }
    }

    async #replace(id,source,{reset=false}={}) {
        if (new TextEncoder().encode(source).length > sourceLimit) throw Error("Swift source exceeds 64 KiB");
        const screen = /^\s*import[ \t]+SwiftUI\b/m.test(source);
        const [renderer] = await Promise.all([
            screen ? import("./snapshot.js") : null,
            this.prepareCompiler(),
        ]);
        if (id !== this.#generation) return;
        const program = screen ? renderer.snapshotWorker : gameWorker;
        // A change of project type needs a different validator.
        const prepared = program === this.#program && this.#spare && !this.#spare.closed
            ? this.#spare : undefined;
        if (prepared) this.#spare = undefined;
        this.cancelEdit();
        const candidate = prepared ?? channel(program);
        try {
            // Compile concurrently with an accepted tap or game tick. Sample
            // only after it has published its state or rolled back. Its caller
            // still receives any action error independently of the build.
            const [{wasm,ms}] = await Promise.all([
                this.#compiler.send({source,screen},5000), candidate.ready,
                this.#pending?.catch(() => {}),
            ]);
            if (id !== this.#generation) {candidate.close();return;}
            const sample = screen
                ? await candidate.send({wasm, previous:reset ? undefined : this.#snapshot},2000)
                : validateFrame(await candidate.send({wasm, state:this.#state, dt:0, x:0, down:0},2000));
            if (id !== this.#generation) {candidate.close();return;}
            this.#active?.close();
            this.#active = candidate;
            this.#program = program;
            this.#snapshot = screen ? sample : undefined;
            this.#state = screen ? Array(8).fill(0) : sample.state;
            return Object.assign(sample,{ms,size:wasm.length});
        } catch (error) {
            candidate.close();
            throw error;
        }
    }

    async tap(snapshot,id,action) {
        if (!snapshot || snapshot !== this.#snapshot || this.#pending || this.#building) return;
        const active = this.#active;
        try {
            this.#pending = active.send({previous:snapshot,event:{id,action}},1500);
            const result = await this.#pending;
            if (active !== this.#active || snapshot !== this.#snapshot) return;
            this.#snapshot = result;
            return result;
        } catch (error) {
            if (active === this.#active) throw error;
        } finally { this.#pending = undefined; }
    }

    async tick(dt,x,down) {
        const active = this.#active;
        if (!active || this.#snapshot || this.#pending || this.#building) return;
        try {
            this.#pending = active.send({state:this.#state,dt,x,down},1500);
            const result = validateFrame(await this.#pending);
            if (active !== this.#active) return;
            this.#state = result.state;
            return result;
        } catch (e) {
            if (active === this.#active) throw e;
        } finally { this.#pending = undefined; }
    }
}
