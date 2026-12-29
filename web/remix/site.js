import {asset, compilerPin, loadCompiler} from "./runtime.js";

const encode = text => new TextEncoder().encode(text);
const shell = ["index.html", "player.css", "player.js", "runtime.js", "snapshot.js", "site.js",
    "LICENSE", "FTLS-LICENSE.txt", "Swift-LICENSE.txt", "WASI-LICENSES.txt"];

export async function website(source, mode, project) {
    if (!["local","pages","offline"].includes(mode)) throw Error("Unknown compiler source");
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
        const response = await asset(name);
        if (!response.ok) throw Error("Missing player file "+name);
        let content = new Uint8Array(await response.arrayBuffer());
        if (name === "index.html") {
            const html = new TextDecoder().decode(content);
            if (!/<html lang="en" data-runtime="(local|pages)">/.test(html)) throw Error("Incompatible player");
            content = encode(html.replace(/data-runtime="(local|pages)"/, 'data-runtime="'+(hosted?"pages":"local")+'"'));
        }
        files.push([name,content]);
    }
    files.push(["project.json",encode(JSON.stringify(project))], ["ftls.json",encode(JSON.stringify(await pin))], ["Main.swift",main]);
    if (!hosted) files.push(["ftls.wasm",new Uint8Array(compiler)]);
    return mode==="offline" ? offline(files) : archive(files);
}

// The offline file contains the original shell too, so another export
// starts with clean templates and only the selected project's source.
async function offline(files) {
    const lengths=files.map(([name,data])=>[name,data.length]);
    const packed=new Blob([JSON.stringify(lengths)+"\n",...files.map(([,data])=>data)]);
    const bytes=new Uint8Array(await new Response(
        packed.stream().pipeThrough(new CompressionStream("gzip"))).arrayBuffer());
    let encoded="";
    // Encode whole groups of three so only the final chunk needs padding.
    for (let i=0;i<bytes.length;i+=24576)
        encoded+=btoa(String.fromCharCode(...bytes.subarray(i,i+24576)));
    const template=new TextDecoder().decode(files.find(([name])=>name==="index.html")[1]);
    const style='<link rel="stylesheet" href="./player.css">';
    const script='<script type="module" src="./player.js"></script>';
    if (!template.includes(style) || !template.includes(script)) throw Error("Incompatible player");
    const policy="default-src 'none'; script-src 'unsafe-inline' 'wasm-unsafe-eval' blob:; "+
        "style-src 'unsafe-inline'; frame-src 'self' about:; worker-src blob:; base-uri 'none'; form-action 'none'";
    const head=template.replace('data-runtime="local"','data-runtime="offline"')
        .replace(/<meta http-equiv="Content-Security-Policy" content="[^"]*">/,
            '<meta http-equiv="Content-Security-Policy" content="'+policy+'">')
        .replace(style,"")
        .replace(script,"").replace("</body>","").replace("</html>","");
    // Source, credits, filenames and all other variable bytes stay in a
    // non-executable base64 block. Only the fixed launcher runs inline.
    return new Blob([head,'<script type="application/octet-stream" id="shaker-data">',encoded,
        '</script><script type="module">(',launchOffline.toString(),')()</script></body></html>'],
        {type:"text/html;charset=utf-8"});
}

async function launchOffline() {
    try {
        const block=document.getElementById("shaker-data");
        const packed=Uint8Array.from(atob(block.textContent),ch=>ch.charCodeAt(0));
        block.remove();
        const bytes=new Uint8Array(await new Response(
            new Blob([packed]).stream().pipeThrough(new DecompressionStream("gzip"))).arrayBuffer());
        const decoder=new TextDecoder("utf-8",{fatal:true});
        const end=bytes.indexOf(10);
        if (end<1 || end>1024) throw Error("Invalid file list");
        const files=new Map();
        let offset=end+1;
        for (const [name,size] of JSON.parse(decoder.decode(bytes.subarray(0,end)))) {
            if (!Number.isSafeInteger(size) || size<0 || size>bytes.length-offset || files.has(name))
                throw Error("Invalid file size or name");
            files.set(name,bytes.subarray(offset,offset+size));
            offset+=size;
        }
        if (offset!==bytes.length) throw Error("Unexpected trailing data");
        function read(name) {
            if (!files.has(name)) throw Error("Missing file "+name);
            return files.get(name);
        }
        Object.defineProperty(globalThis,"shakerFile",{value:read});
        const css=document.createElement("style");
        css.textContent=decoder.decode(read("player.css"));
        document.head.append(css);
        // Resolve only the four known player modules, in dependency order.
        const modules=new Map();
        for (const name of ["snapshot.js","runtime.js","site.js","player.js"]) {
            let code=decoder.decode(read(name));
            for (const [path,url] of modules)
                code=code.replaceAll(JSON.stringify("./"+path),JSON.stringify(url));
            modules.set(name,URL.createObjectURL(new Blob([code],{type:"text/javascript"})));
        }
        await import(modules.get("player.js"));
    } catch (error) {
        document.getElementById("reason").textContent="Could not open this offline copy. "+error.message;
        document.getElementById("error").hidden=false;
    }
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
