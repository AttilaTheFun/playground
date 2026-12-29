// A run uses Isomer's existing SwiftUI reactor and swift_ffi dependency
// channel. The compiler has no access to the reactor's storage.
import { BlobReader, BlobWriter, Tags, Types, decodeWith, encodeWith,
         readHandleBits, swiftFunction } from "../swift_ffi_runtime.js";
import { FTLSCompiler } from "./compiler.js";
import { compileView } from "./live-view.js";

const key = "ftls.view.v1";
const args = Types.array(Types.int32);

// One typed list per body evaluation, including any literal UTF-8.
function encodeBody(operations) {
  const writer = new BlobWriter();
  writer.header(Tags.list, 0);
  writer.i64(BigInt(operations.length));
  for (const op of operations) {
    writer.header(Tags.list, 0);
    writer.i64(5n);
    Types.string.encode(writer, op.name);
    Types.string.encode(writer, op.text);
    Types.int32.encode(writer, op.tag);
    Types.int32.encode(writer, op.alignment);
    Types.double.encode(writer, op.spacing ?? NaN);
  }
  return writer.data();
}

function createSession(project, view) {
  let refresh;
  function dispatcher(bytes, getRuntime) {
    const reader = new BlobReader(bytes);
    if (new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength).getInt32(0, true) === Tags.handle) {
      // The view supplies a refresh callback on appearance. Invoke only
      // between event turns, after a complete replacement is available.
      const runtime = getRuntime();
      const update = swiftFunction(runtime, readHandleBits(reader, "closure"), [], null);
      refresh = () => {
        update();
        runtime.call("iso_hot_render");
      };
      return encodeWith(Types.bool, true);
    }
    const [slot, value] = decodeWith(args, bytes);
    if (slot === -1) return encodeBody(view.body());
    return encodeWith(Types.int32, view.action(slot, value));
  }
  return {
    dependencies: { [key]: { key, factory: false, dispatcher } },
    replace(id, next) {
      if (project !== id || view.identity !== next.identity || !refresh) return false;
      const previous = view;
      view = next;
      try { refresh(); }
      catch (error) { view = previous; throw error; }
      return true;
    },
  };
}

export class LiveCompiler {
  #compiler;
  #session;
  #host;
  #generation = 0;

  async compile(source) {
    // Diagnostics leave the Worker warm. A fatal failure closes it.
    if (!this.#compiler || this.#compiler.closed) this.#compiler = new FTLSCompiler();
    return compileView(this.#compiler, source);
  }

  async run(runner, view, project, environment) {
    if (this.#session?.replace(project, view)) return "running";
    const generation = ++this.#generation;
    if (!this.#host) {
      const response = await fetch(new URL("./host.wasm", import.meta.url));
      if (!response.ok) throw new Error("Missing FTLS SwiftUI host");
      const bytes = await response.arrayBuffer();
      if (generation !== this.#generation) throw new Error("Cancelled FTLS run");
      this.#host = bytes;
    }
    const session = createSession(project, view);
    const result = await runner.run(this.#host, project, environment, session.dependencies);
    this.#session = session;
    return result;
  }

  stop() {
    this.#session = null;
    this.#generation++;
  }
}
