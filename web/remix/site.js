import {compilerPin, loadCompiler} from "./runtime.js";

const encode = text => new TextEncoder().encode(text);
const shell = ["index.html", "player.css", "player.js", "runtime.js", "snapshot.js", "site.js",
    "LICENSE", "FTLS-LICENSE.txt", "Swift-LICENSE.txt"];

export async function website(source, mode, project) {
    if (!["local","pages"].includes(mode)) throw Error("Unknown compiler source");
    const main = encode(source);
    if (main.length > 65536) throw Error("Swift source exceeds 64 KiB");
    const pin = compilerPin();
    const hosted = mode === "pages";
    let compiler;
    try {
        compiler = await loadCompiler(hosted ? "pages" : document.documentElement.dataset.runtime, pin);
    } catch (e) {
        if (hosted) throw Error("The pinned compiler is unavailable on Pages. Include it in the ZIP instead.");
        throw e;
    }
    // Only ship the trusted player files and the exact running Swift. Never
    // serialize the live DOM, the address, or any unrelated project files.
    const files = [];
    for (const name of shell) {
        const response = await fetch("./"+name, {credentials:"omit", redirect:"error", referrerPolicy:"no-referrer"});
        if (!response.ok) throw Error("Missing player file "+name);
        let content = new Uint8Array(await response.arrayBuffer());
        if (name === "index.html") {
            const html = new TextDecoder().decode(content);
            if (!/<html lang="en" data-runtime="(local|pages)">/.test(html)) throw Error("Incompatible player");
            content = encode(html.replace(/data-runtime="(local|pages)"/, 'data-runtime="'+mode+'"'));
        }
        files.push([name,content]);
    }
    files.push(["project.json",encode(JSON.stringify(project))], ["ftls.json",encode(JSON.stringify(await pin))], ["Main.swift",main]);
    if (!hosted) files.push(["ftls.wasm",new Uint8Array(compiler)]);
    return archive(files);
}

// Small ZIP32 archive with fixed ASCII paths. DEFLATE where the browser
// supports raw streams, otherwise use the ZIP store method.
const checksums = Array.from({length:256}, (_,i) => {
    for (let b=0;b<8;b++) i = (i >>> 1) ^ ((i & 1) ? 0xedb88320 : 0);
    return i;
});

async function archive(files) {
    const parts = [], directory = [];
    let offset = 0, size = 0;
    for (const [name,data] of files) {
        const path = encode(name);
        let crc = -1;
        for (const byte of data) crc = checksums[(crc^byte)&255] ^ (crc>>>8);
        let stream;
        try { stream = new CompressionStream("deflate-raw"); } catch {}
        const packed = stream ? new Uint8Array(await new Response(
            new Blob([data]).stream().pipeThrough(stream)).arrayBuffer()) : data;
        const local = new DataView(new ArrayBuffer(30));
        local.setUint32(0,0x04034b50,true);
        local.setUint16(4,20,true);
        local.setUint16(8,stream ? 8 : 0,true);
        local.setUint16(12,33,true);
        local.setUint32(14,~crc,true);
        local.setUint32(18,packed.length,true);
        local.setUint32(22,data.length,true);
        local.setUint16(26,path.length,true);
        parts.push(local,path,packed);
        const entry = new DataView(new ArrayBuffer(46));
        entry.setUint32(0,0x02014b50,true);
        entry.setUint16(4,20,true);
        new Uint8Array(entry.buffer).set(new Uint8Array(local.buffer,4),6);
        entry.setUint32(42,offset,true);
        directory.push(entry,path);
        offset += 30 + path.length + packed.length;
        size += 46 + path.length;
    }
    const end = new DataView(new ArrayBuffer(22));
    end.setUint32(0,0x06054b50,true);
    end.setUint16(8,files.length,true);
    end.setUint16(10,files.length,true);
    end.setUint32(12,size,true);
    end.setUint32(16,offset,true);
    return new Blob([...parts,...directory,end],{type:"application/zip"});
}
