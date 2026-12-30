import {Player,asset} from "./runtime.js";

const el = id => document.getElementById(id);
const canvas = document.querySelector("canvas");
const context = canvas.getContext("2d");
let player = new Player();
let pendingFile, review, reviewTimer;

function takeReview() {
    clearTimeout(reviewTimer);
    const candidate = review;
    review = undefined;
    return candidate;
}

function cancelReview() {
    takeReview()?.close();
}

const projectURL = location.href;
let originalSource = "";
const code = el("code");
const utf8 = new TextDecoder("utf-8",{fatal:true});
const bytes = text => new TextEncoder().encode(text);
let originLabel = "Shaker Slalom";
const projectName = el("projectName");
const offline = document.documentElement.dataset.runtime==="offline";
// A cached copy of the previous page has no hosted export control.
const online = el("online");
function fileName() {
    const stem = projectName.value.trim().replace(/[^a-zA-Z0-9_-]+/g,"-").replace(/^-+|-+$/g,"").slice(0,64);
    const reserved = /^(con|prn|aux|nul|com[1-9]|lpt[1-9])$/i;
    return (stem && !reserved.test(stem) ? stem : "Shaker")+".zip";
}
function updateDownload() {
    el("download").textContent = "Download "+fileName();
    el("offline").textContent = "Save "+fileName().replace(/\.zip$/,".html");
}
projectName.oninput = updateDownload;
let runningSource, remix = false, playing = false, ready = false;
let pointer = 180, down = 0, starting = false, key = 0, last = 0, phase = 0;
let busy = false;
let nextFrame;
let shareGeneration = 0;

async function readLimited(stream, limit) {
    const reader = stream.getReader();
    const buffer = new Uint8Array(limit);
    let used = 0;
    try {
        for (;;) {
            const {done,value} = await reader.read();
            if (done) break;
            if (used + value.length > limit) throw Error("Link exceeds the size limit");
            buffer.set(value,used);
            used += value.length;
        }
        return utf8.decode(buffer.subarray(0,used));
    } finally { await reader.cancel(); }
}

async function loadProject() {
    // Bound the whole fragment before splitting fields or decoding escapes.
    if (location.hash.length > 90011) throw Error("Link exceeds the size limit");
    const parameters = new URLSearchParams(location.hash.slice(1));
    // The first published links omitted the version. Never guess at a
    // newer format or fetch its Gist before checking the version.
    const versions = parameters.getAll("v");
    if (versions.length > 1) throw Error("Expected one link version");
    if (versions.length && versions[0] !== "1")
        throw Error("This player cannot open this link version. Ask the sender for the Swift file.");
    if (location.hash && parameters.size !== versions.length + 1)
        throw Error("Expected one project per link");
    if (parameters.has("swift")) {
        const data = parameters.get("swift");
        if (data.length > 90000) throw Error("Link exceeds the size limit");
        if (!/^[\w-]+$/.test(data)) throw Error("Invalid source link");
        const zipped = Uint8Array.from(atob(data.replaceAll("-","+").replaceAll("_","/")),c=>c.charCodeAt(0));
        projectName.value = "Shared Swift";
        originLabel = "an unverified link";
        el("author").textContent = "Shared Swift · Unverified";
        document.title = "Shared Swift · Shaker";
        return readLimited(new Blob([zipped]).stream().pipeThrough(new DecompressionStream("gzip")),65536);
    }
    if (parameters.has("gist")) {
        if (offline) throw Error("Open a pinned Gist in the online player.");
        const id = parameters.get("gist");
        if (!/^[a-f0-9]{5,64}\/[a-f0-9]{40}$/.test(id)) throw Error("A Gist ID and pinned revision are required");
        const response = await fetch("https://api.github.com/gists/"+id, {credentials:"omit",redirect:"error"});
        if (!response.ok) throw Error("Could not open this Gist ("+response.status+")");
        const gist = JSON.parse(await readLimited(response.body,524288));
        const file = gist.files?.["Main.swift"];
        if (file?.truncated || typeof file?.content!=="string" || file.encoding==="base64")
            throw Error("Use a Gist with a complete UTF-8 Main.swift file");
        projectName.value = "Shared Swift";
        originLabel = "Gist @" + String(gist.owner?.login ?? "unknown").slice(0,128);
        el("author").textContent = originLabel;
        document.title = "Gist · Shaker";
        return file.content;
    }
    if (location.hash) throw Error("Unknown project link");
    const [metadata,response] = await Promise.all(["project.json","Main.swift"].map(asset));
    if (!metadata.ok) throw Error("Missing project.json");
    const project = JSON.parse(await readLimited(metadata.body,8192));
    if (typeof project.name!=="string" || typeof project.origin!=="string") throw Error("Invalid project metadata");
    projectName.value = project.name.slice(0,64);
    originLabel = project.origin.slice(0,256);
    el("author").textContent = originLabel;
    document.title = projectName.value+" · Shaker";
    if (!response.ok) throw Error("Missing Main.swift");
    return readLimited(response.body,65536);
}

async function present(result) {
    if (!result) return;
    const preview = el("screen");
    if (result.tree) {
        const {renderScreen} = await import("./snapshot.js");
        const view = renderScreen(result.tree, async (id,action) => {
            if (busy || el("sharing").open) return;
            try {
                error("");
                await present(await player.tap(result,id,action));
            } catch (e) { error(e.message); }
        });
        playing = starting = false;
        if (projectName.value==="Shared Swift") projectName.value=result.screen.replace(/Screen$/,"") || "SwiftUI";
        document.title = projectName.value+" · Shaker";
        // Only restore focus if it is still in the preview at publication.
        // IDs are unsigned 64-bit values, so keep them as decimal strings.
        const focus = document.activeElement;
        const identity = !pendingFile && preview.contains(focus) && focus.dataset.nodeId;
        preview.replaceChildren(view);
        if (identity) {
            for (const button of preview.querySelectorAll("button[data-node-id]")) {
                if (button.dataset.nodeId === identity) { button.focus(); break; }
            }
        }
    } else {
        preview.replaceChildren();
        paint(result);
    }
    preview.hidden = !result.tree;
    el("approximate").hidden = !result.tree;
    el("stage").hidden = !!result.tree;
    el("play").setAttribute("aria-label",result.tree ? "SwiftUI project" : "Game");
}

function paint({state,frame}) {
    context.setTransform(2,0,0,2,0,0);
    context.clearRect(0,0,360,600);
    for (let i=0;i<frame.length;i+=8) {
        const [kind,color,x,y,a,b,c,d] = frame.subarray(i,i+8);
        context.fillStyle = "#"+color.toString(16).padStart(6,"0");
        if (kind===1) context.fillRect(x,y,a,b);
        else {
            context.beginPath();
            if (kind===2) context.ellipse(x,y,a,b,0,0,Math.PI*2);
            else {context.moveTo(x,y);context.lineTo(a,b);context.lineTo(c,d);}
            context.fill();
        }
    }
    phase = state[0];
    const score = state[1];
    playing = phase===1;
    el("hud").hidden = !playing;
    el("score").textContent = String(score).padStart(2,"0");
    el("intro").hidden = playing;
    if (!playing) {
        el("start").disabled = false;
        el("start").textContent = phase===0 ? "Start run" : "Try again";
        el("hint").textContent = phase===0 ? "Drag to ski between the flags" :
            score+" "+(score===1 ? "gate" : "gates")+" cleared";
    }
}

function error(message,canReset=false) {
    el("reset").hidden = !canReset;
    el("reason").textContent = canReset
        ? message+". Starting over resets the preview to its initial values. Your Swift stays intact."
        : message;
    el("error").hidden = !message;
}

function schedule() {
    if (nextFrame === undefined && (playing || starting) && !busy && el("editor").hidden)
        nextFrame = requestAnimationFrame(tick);
}

async function tick(now) {
    nextFrame = undefined;
    if (busy || !el("editor").hidden || !(playing || starting)) return;
    const dt = Math.min(0.04,Math.max(0,(now - last)/1000));
    last = now;
    if (key) pointer = Math.min(360, Math.max(0, pointer + key * 330 * dt));
    const action = starting ? 2 : down || Math.abs(key);
    starting = false;
    try {
        const result = await player.tick(dt,pointer,action);
        if (result) paint(result);
        schedule();
    } catch (e) { error("Game paused. " + e.message); }
}

function resetInput() { down = key = 0; }
function start() {
    if (!ready || busy || playing) return;
    last = performance.now();
    pointer = 180;
    starting = true;
    schedule();
}
el("start").onclick = start;
function steer(e) {
    const rect = canvas.getBoundingClientRect();
    pointer = Math.max(0,Math.min(360,360*(e.clientX-rect.left)/rect.width));
}
canvas.onpointerdown = e => {
    if (!playing || !e.isPrimary) return;
    canvas.setPointerCapture(e.pointerId);
    down = 1;
    steer(e);
};
canvas.onpointermove = e => { if (down && e.isPrimary) steer(e); };
canvas.onlostpointercapture = resetInput;
window.addEventListener("blur",resetInput);
window.addEventListener("keydown",e => {
    if (!el("editor").hidden || el("sharing").open) return;
    if (e.key==="ArrowLeft" || e.key==="ArrowRight") {
        e.preventDefault();
        key = e.key==="ArrowLeft" ? -1 : 1;
    }
});
window.addEventListener("keyup",e => { if (e.key==="ArrowLeft" || e.key==="ArrowRight") key=0; });

function editor(show) {
    // Opening another file or returning to the editor cancels pending link preparation.
    shareGeneration++;
    el("editor").hidden = !show;
    code.readOnly = busy || !remix;
    if (!show) { player.cancelEdit(); cancelReview(); }
    if (!show && ready) error("");
    el("run").hidden = !remix;
    resetInput();
    if (!show) {last=performance.now(); schedule();}
}
el("source").onclick = () => editor(true);
el("save").onclick = () => {
    const anchor = document.createElement("a");
    const url = URL.createObjectURL(new Blob([code.value],{type:"text/plain;charset=utf-8"}));
    anchor.href = url;
    anchor.download = "Main.swift";
    anchor.click();
    setTimeout(()=>URL.revokeObjectURL(url), 60000);
};
el("open").onclick = () => el("file").click();
el("file").onchange = async event => {
    try {
        const file = event.target.files[0];
        if (!file || busy || el("open").disabled) return;
        event.target.value = "";
        if (file.size > 65536) throw Error("Select a Swift file up to 64 KiB");
        if (remix && !confirm("Replace your editable copy? Save it first if you want to keep it.")) return;
        const previous = code.value;
        el("open").disabled = true;
        let selected;
        try { selected = utf8.decode(await file.arrayBuffer()); }
        finally { el("open").disabled = busy; }
        if (busy || code.value !== previous || el("sharing").open) throw Error("The editor changed. Open the file again.");
        player.cancelEdit();
        replaceSource(selected);
        pendingFile = file.name.replace(/\.swift$/i,"").slice(0,64) || "Local Swift";
        el("remix").disabled = false;
        el("remix").click();
        el("share").disabled = true;
        el("build").textContent = "Review and run";
        // Keep the last good preview independent. Only warm the new
        // compiler after a successful selection, never send Swift here.
        cancelReview();
        if (ready) {
            const candidate = review = new Player();
            reviewTimer = setTimeout(cancelReview, 30000);
            candidate.prepareCompiler().catch(() => {
                if (review === candidate) cancelReview();
            });
        }
        error("");
    } catch (e) { error(e.message); }
};
// A successful Run updates the preview. Only opening source changes the
// comparison point. A browser download can be cancelled without telling us.
function replaceSource(source) {
    code.value = source;
    originalSource = code.value; // textarea normalizes line endings
    trackEdits();
}
function warnBeforeLeaving(event) {
    event.preventDefault();
    event.returnValue = true;
}
function trackEdits() {
    const edited = code.value !== originalSource;
    el("filename").textContent = edited ? "Main.swift •" : "Main.swift";
    el("filename").title = edited ? "Changed since opening" : "";
    if (edited) window.addEventListener("beforeunload", warnBeforeLeaving);
    else window.removeEventListener("beforeunload", warnBeforeLeaving);
}
window.addEventListener("hashchange", () => {
    if (location.href === projectURL) return;
    if (code.value !== originalSource && !confirm("Open another project and discard your edits? Save a copy first to keep them.")) {
        history.replaceState(history.state, "", projectURL);
        return;
    }
    window.removeEventListener("beforeunload", warnBeforeLeaving);
    location.reload();
});
el("close").onclick = () => editor(false);
el("remix").onclick = () => {
    const opening = !remix || el("editor").hidden;
    remix = true;
    el("remix").textContent = "Edit Swift";
    if (!pendingFile) el("author").textContent = "Remix of " + originLabel;
    editor(true);
    // In Safari, appending the sandbox frame on the first input loses
    // that edit's Undo entry. Prepare it before the textarea gets focus.
    if (opening && !pendingFile) player.prepareEdit();
    code.focus();
    code.setSelectionRange(0,0);
    code.scrollTop = 0;
};
code.oninput = () => {
    shareGeneration++;
    trackEdits();
    // Undo can restore the running source. Keep its Redo history intact
    // by leaving the empty frame in place until Run, close or file switch.
    el("share").disabled = !!pendingFile || code.value !== runningSource;
    error("");
};
async function build(reset=false) {
    if (busy) return;
    busy = true;
    el("remix").disabled = el("open").disabled = el("run").disabled = true;
    code.readOnly = true;
    error("");
    const text = code.value;
    el("build").textContent = "Compiling Swift…";
    // Reuse a warm compiler and compatible state only within a project.
    // A file stays pending across failures, even if the source matches.
    const candidate = pendingFile ? takeReview() ?? new Player() : player;
    try {
        const result = await candidate.build(text,{reset});
        await present(result);
        if (pendingFile) {
            player.close();
            player = candidate;
            projectName.value = pendingFile;
            pendingFile = undefined;
            originLabel = "a local file";
            el("author").textContent = "Local Swift";
            document.title = projectName.value+" · Shaker";
            starting = false;
        }
        ready = true;
        runningSource = text;
        el("build").textContent = "FTLS · "+result.ms.toFixed(1)+" ms · "+result.size+" B Wasm";
        el("share").disabled = code.value !== runningSource;
        if (remix && text === code.value) editor(false);
        performance.mark("shaker:ready");
    } catch (e) {
        if (candidate !== player) candidate.close();
        el("build").textContent = ready ? "Previous build retained" : "Build failed";
        // A new native app can reach a recipient before Pages finishes
        // updating. Never suggest a reload once someone is editing.
        const openingLink = !ready && !remix && !pendingFile && !offline && location.hash;
        const message = openingLink
            ? e.message.trimEnd()+"\nThis link may need a newer Swift compiler. Reload the page after the player updates."
            : e.message;
        error(message,ready && e.canReset && code.value===text);
        editor(true);
    } finally {
        busy = false;
        code.readOnly = !remix;
        el("remix").disabled = el("open").disabled = el("run").disabled = false;
        schedule();
    }
}
el("run").onclick = () => build();
el("reset").onclick = () => build(true);

el("share").onclick = async () => {
    const generation = ++shareGeneration;
    const source = runningSource;
    const current = () => generation === shareGeneration && ready && !busy &&
        !pendingFile && source === runningSource && source === code.value;
    if (!current()) return;
    try {
        const data = bytes(source);
        const stream = new Blob([data]).stream().pipeThrough(new CompressionStream("gzip"));
        const zipped = new Uint8Array(await new Response(stream).arrayBuffer());
        if (!current()) return;
        if (!offline) {
            // Avoid passing a near-limit file as 65,536 arguments on mobile.
            let binary = "";
            for (let i=0;i<zipped.length;i+=8192)
                binary += String.fromCharCode(...zipped.subarray(i,i+8192));
            const slug = btoa(binary).replaceAll("+","-").replaceAll("/","_").replace(/=+$/,"");
            const url = new URL(location.pathname,location.origin);
            url.hash = "swift="+slug;
            el("link").value = url.href;
        } else {
            el("privacy").textContent="Anyone with the file can see and remix the Swift. Check for private information before sharing.";
        }
        el("summary").textContent = "Main.swift · "+data.length+" bytes · "+zipped.length+" compressed. No external assets.";
        el("preview").textContent = source;
        el("link").hidden = true;
        el("copy").hidden = offline;
        el("send").hidden = offline || !navigator.share;
        el("site").open = offline;
        if (online) {
            el("onlineOption").hidden = offline;
            online.checked = false;
        }
        el("siteStatus").textContent = "";
        el("credit").textContent = el("author").textContent;
        updateDownload();
        el("sharing").showModal();
    } catch (e) { if (current()) error(e.message); }
};
function reviewing(generation) {
    return generation === shareGeneration && el("sharing").open;
}
el("send").onclick = async () => {
    const generation = shareGeneration;
    try {
        await navigator.share({url:el("link").value});
        if (reviewing(generation)) el("sharing").close();
    } catch (e) {
        if (reviewing(generation) && e.name !== "AbortError") el("link").hidden = false;
    }
};
el("cancel").onclick = () => el("sharing").close();
el("copy").onclick = async () => {
    const generation = shareGeneration;
    try {
        await navigator.clipboard.writeText(el("link").value);
        if (!reviewing(generation)) return;
        el("sharing").close();
        el("share").textContent = "Copied";
        setTimeout(()=>el("share").textContent="Share",1500);
    } catch {
        if (!reviewing(generation)) return;
        el("link").hidden = false;
        el("link").select();
    }
};
el("open").disabled = el("remix").disabled = true;
try {
    replaceSource(await loadProject());
    await build();
} catch (e) { error(e.message); }
finally { el("open").disabled = false; }

el("sharing").addEventListener("close", () => {
    if (el("sharing").open) return;
    shareGeneration++;
    el("link").value = "";
    el("preview").textContent = "";
});
el("download").onclick = () => download(!offline && online?.checked ? "pages" : "local");
el("offline").onclick = () => download("offline");
async function download(mode) {
    const generation = shareGeneration;
    const source = runningSource;
    const project = {name:projectName.value.trim() || "Shaker", origin:el("author").textContent};
    const filename = mode==="offline" ? fileName().replace(/\.zip$/,".html") : fileName();
    const status = el("siteStatus");
    el("download").disabled = el("offline").disabled = projectName.disabled = true;
    if (online) online.disabled = true;
    status.textContent = mode==="offline" ? "Preparing offline copy…" : "Preparing website…";
    try {
        const {website} = await import("./site.js");
        const file = await website(source, mode, project);
        if (!reviewing(generation) || runningSource !== source) return;
        const url = URL.createObjectURL(file);
        const anchor = document.createElement("a");
        anchor.href = url;
        anchor.download = filename;
        anchor.click();
        setTimeout(() => URL.revokeObjectURL(url), 60000);
        status.textContent = filename+" · "+(file.size / 1024).toFixed(0)+" KiB";
    } catch (e) {
        if (generation === shareGeneration) status.textContent = e.message;
    } finally {
        el("download").disabled = el("offline").disabled = projectName.disabled = false;
        if (online) online.disabled = false;
        if (reviewing(generation)) status.scrollIntoView({block:"nearest"});
    }
}
