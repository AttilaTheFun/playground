// Browser platform services shared by standalone Shaker viewports. The Swift
// executable interprets physical device codes, mixes audio and owns all state.
import {swiftPreview} from "./SwiftPreview.js";

export function viewportHost() {
    // Separate exports on one origin keep independent checkpoints. A remix
    // fragment, cache query or explicit index.html still opens the same game.
    // Running the same game from two Shaker projects must not replace
    // either checkpoint or the one from playing the public link.
    const folder = window.parent !== window && /^shaker-folder-[a-f0-9-]{36}$/i.test(window.name)
        ? window.name : "";
    // Only the matching sibling editor can attach its live preview. A
    // regular Run uses its own persistent checkpoint, a preview is scratch.
    const preview = (() => {
        const frame = folder && window.frameElement;
        const editor = document.head.querySelector('meta[name="shaker-editor"][content="../app/"]');
        if (!frame?.shakerOrbit || !editor) return null;
        const app = new URL(editor.content, location.href);
        const owner = new URL(frame.ownerDocument.URL);
        if (owner.origin !== app.origin ||
            (owner.pathname !== app.pathname && owner.pathname !== app.pathname + "index.html")) return null;
        return frame.shakerOrbit;
    })();
    const gamePath = new URL(".", import.meta.url).pathname + folder;
    const typing = e => e.target?.isContentEditable || /^(INPUT|TEXTAREA|SELECT)$/.test(e.target?.nodeName);
    const events = [];
    const pending = [];
    let active = true, context, end = 0, lastPad = "", input = "";
    // Saving is synchronous. Acquire the game's lock while it has focus,
    // before the pilot reaches a checkpoint. Never queue a write for later.
    let slot, checkpoint = null, conflict = false;
    let locks, claim, release, turns;
    function claimSlot() {
        if (!locks || claim || conflict || !active || document.hidden || !document.hasFocus()) return;
        // Some hosts keep two visible players focused. The next actual
        // input can then ask the other window to yield the writer. No
        // profiles cross this channel and it never authorizes a write.
        if (!turns && typeof BroadcastChannel === "function") {
            try {
                turns = new BroadcastChannel(slot);
                turns.onmessage = event => {
                    if (event.data === "turn" && release) releaseSlot();
                };
            } catch {}
        }
        const request = claim = new AbortController();
        locks.request(slot, {signal: request.signal}, () => {
            if (claim !== request) return;
            return new Promise(done => { release = done; });
        }).catch(() => {
            if (claim === request) claim = undefined;
        });
    }
    function releaseSlot() {
        claim?.abort();
        release?.();
        claim = release = undefined;
    }
    window.addEventListener("pagehide", () => {
        releaseSlot();
        turns?.close();
        turns = undefined;
    });
    window.addEventListener("pageshow", claimSlot);
    const movieRate = 30;
    let recorder, stream, output, mix, ticket = 0;
    let captureNotice = "", finalizing = false, hasAudio = false;
    function download(data, name) {
        if (!data?.size) return false;
        const link = document.createElement("a");
        link.href = URL.createObjectURL(data);
        link.download = name;
        document.body.append(link);
        link.click();
        link.remove();
        setTimeout(() => URL.revokeObjectURL(link.href), 60000);
        return true;
    }
    function closeCapture() {
        if (recorder?.state === "recording") recorder.stop();
        stream?.getTracks().forEach(track => track.stop());
        stream = recorder = mix = undefined;
        finalizing = hasAudio = false;
    }
    function interruptCapture() {
        if (!recorder) return;
        ++ticket;
        closeCapture();
        captureNotice = "%failed";
    }
    const write = entry => {
        if (events.length >= 128) events.splice(0, events.length, "blur");
        events.push(entry);
    };
    function unlock() {
        if (context?.state === "closed") {
            if (mix) interruptCapture();
            context = undefined;
            pending.length = 0;
            end = 0;
        }
        if (!context && window.AudioContext) {
            try { context = new AudioContext({latencyHint: "interactive"}); } catch {}
        }
        if (context && context.state !== "running") context.resume().catch(() => {});
    }
    function suspend() {
        releaseSlot();
        if (recorder?.state === "recording") interruptCapture();
        events.length = 0;
        write("blur");
        active = false;
        // Report the first poll after focus, even with no controller.
        lastPad = undefined;
        // A suspended context freezes its clock. Discard the short queue
        // before it can play the previous scene on the next gesture.
        for (const block of pending) block.source.stop();
        pending.length = 0;
        end = 0;
        if (context) context.suspend().catch(() => {});
    }
    if (preview) {
        // Typing beside the flight releases steering. Only leaving the
        // editor itself pauses the simulation and its audio clock.
        const leaveEditor = () => {
            if (!window.parent.document.hasFocus()) suspend();
        };
        window.addEventListener("blur", () => {
            events.length = 0;
            write("unfocus");
            active = false;
            lastPad = undefined;
            leaveEditor();
        });
        window.parent.addEventListener("blur", leaveEditor);
        window.addEventListener("pagehide", () => window.parent.removeEventListener("blur", leaveEditor));
    } else {
        window.addEventListener("blur", suspend);
    }
    function resume() {
        active = true;
        claimSlot();
        if (claim && !release) turns?.postMessage("turn");
    }
    window.addEventListener("focus", resume);
    document.addEventListener("visibilitychange", () => {
        if (document.hidden) suspend();
        else resume();
    });
    window.addEventListener("contextmenu", e => { if (!typing(e)) e.preventDefault(); });
    window.addEventListener("pointerdown", e => {
        // Touch controls consume the gesture, so a tap in the game
        // doesn't necessarily move keyboard focus off Shaker's toolbar.
        if (folder && !typing(e) && !document.hasFocus()) window.focus();
        unlock();
        resume();
        input = e.pointerType;
        if (e.button === 2 && !typing(e)) write("+MouseRight");
    }, true);
    window.addEventListener("pointerup", e => {
        if (e.button === 2) write("-MouseRight");
    }, true);
    window.addEventListener("pointercancel", () => write("cancel"), true);
    window.addEventListener("touchend", unlock, {passive: true, capture: true});
    window.addEventListener("keydown", e => {
        if (typing(e) || e.metaKey || e.ctrlKey || e.altKey || e.isComposing || e.key === "Tab") return;
        if (e.code === "Space" || e.code.startsWith("Arrow")) e.preventDefault();
        if (e.repeat) return;
        input = "keys";
        resume();
        unlock();
        write("+" + e.code);
    }, true);
    window.addEventListener("keyup", e => write("-" + e.code), true);
    return {
        ...swiftPreview(download, preview),
        ...replayIO(),
        isProjectRun() { return !!folder && !preview; },
        readLocal(key) {
            if (preview || !key.startsWith("orbit-lost-chord-")) return "";
            const name = key + "@" + gamePath;
            if (name !== slot) {
                releaseSlot();
                turns?.close();
                turns = undefined;
                slot = name;
                checkpoint = null;
                try { locks = navigator.locks; } catch {}
            }
            try {
                checkpoint = localStorage.getItem(slot);
                conflict = false;
                claimSlot();
                return checkpoint || "";
            } catch { return ""; }
        },
        localConflict() { return conflict; },
        writeLocal(key, text) {
            if (preview || conflict || slot !== key + "@" + gamePath || text.length > 1000000) return false;
            try {
                // Another tab may have saved between turns. Only an explicit
                // read can adopt that checkpoint, never Resume or Retry.
                if (localStorage.getItem(slot) !== checkpoint) {
                    conflict = true;
                    releaseSlot();
                    return false;
                }
                if (locks && !release) {
                    claimSlot();
                    return false;
                }
                localStorage.setItem(slot, text);
                checkpoint = text;
                return true;
            } catch { return false; }
        },
        events() {
            if (active && navigator.getGamepads) {
                let pad;
                try { pad = Array.from(navigator.getGamepads()).find(p => p?.mapping === "standard"); } catch {}
                const current = pad ? [
                    ...[0, 1, 2, 3].map(i => pad.axes[i] || 0),
                    pad.buttons.slice(0, 31).reduce((v, b, i) => b.pressed ? v | (1 << i) : v, 0)
                ].join(",") : "";
                if (current !== lastPad) {
                    lastPad = current;
                    write("@" + (current || "0,0,0,0,0"));
                }
            }
            if (input) { write(":" + input); input = ""; }
            // Blur and visibility changes clear input independently of the movie.
            if (captureNotice) { events.push(captureNotice); captureNotice = ""; }
            return events.length ? events.splice(0).join("\n") : "";
        },
        saveSession(text, name) {
            return download(new Blob([text], {type: "application/json"}), name);
        },
        captureVideo(sound) {
            const view = Array.from(document.querySelectorAll("canvas")).find(c => c.id !== "canvas" && c.width > 0);
            if (!view?.captureStream || !window.MediaRecorder || recorder || document.hidden ||
                (sound && context?.state !== "running")) return false;
            const id = ++ticket;
            captureNotice = "";
            output = undefined;
            try {
                stream = view.captureStream(movieRate);
                if (sound) {
                    mix = context.createMediaStreamDestination();
                    stream.addTrack(mix.stream.getAudioTracks()[0]);
                }
                const type = ["video/mp4;codecs=avc1.42001f,mp4a.40.2", "video/webm;codecs=vp8,opus", "video/mp4", "video/webm"]
                    .find(t => MediaRecorder.isTypeSupported(t));
                recorder = new MediaRecorder(stream, {mimeType: type || "", videoBitsPerSecond: 7200000});
                const parts = [];
                const mimeType = recorder.mimeType;
                recorder.ondataavailable = e => { if (e.data.size > 0) parts.push(e.data); };
                recorder.onerror = () => { if (id === ticket) interruptCapture(); };
                recorder.onstop = () => {
                    if (id !== ticket) return;
                    if (!finalizing) return interruptCapture();
                    output = new Blob(parts, {type: mimeType || parts[0]?.type});
                    closeCapture();
                    captureNotice = output.size ? "%ready" : "%failed";
                };
                recorder.start(1000);
                return true;
            } catch {
                ++ticket;
                closeCapture();
                return false;
            }
        },
        finishVideo(keep) {
            if (!keep) {
                ++ticket;
                captureNotice = "";
                output = undefined;
                closeCapture();
                return true;
            }
            if (recorder?.state !== "recording") return false;
            // Swift has submitted the frozen frame and the last PCM buffer.
            // Give the canvas one capture period and drain the audio clock.
            const id = ticket, earliest = performance.now() + 1000 / movieRate;
            const audioEnd = mix ? end : 0;
            stream.getVideoTracks()[0]?.requestFrame?.();
            requestAnimationFrame(function drain() {
                if (id !== ticket) return;
                if (document.hidden || recorder?.state !== "recording" ||
                    (mix && (!hasAudio || context.state !== "running"))) return interruptCapture();
                const now = performance.now();
                if (now < earliest || (mix && context.currentTime < audioEnd)) {
                    if (now > earliest + 1000) return interruptCapture();
                    requestAnimationFrame(drain);
                    return;
                }
                finalizing = true;
                recorder.stop();
            });
            return true;
        },
        saveVideo(name) {
            return download(output, name + (output?.type.includes("mp4") ? ".mp4" : ".webm"));
        },
        submit(samples, rate, lead = 0.048, limit = 0.125) {
            // Editing source releases the controls and speakers. The movie
            // still needs the score while its parent editor is foreground.
            if (context?.state !== "running" || (!active && !(mix && preview && window.parent.document.hasFocus()))) {
                if (mix) interruptCapture();
                return false;
            }
            if (!(lead > 0 && lead <= limit && limit <= 0.200) || end > context.currentTime + limit) return false;
            const bytes = atob(samples);
            if (bytes.length % 4 || !bytes.length) return false;
            const count = bytes.length / 4;
            const buffer = context.createBuffer(2, count, rate);
            for (let ch = 0; ch < 2; ch++) {
                const out = buffer.getChannelData(ch);
                for (let i = 0, k = ch * 2; i < count; i++, k += 4) {
                    const value = bytes.charCodeAt(k) | bytes.charCodeAt(k + 1) << 8;
                    out[i] = (value >= 32768 ? value - 65536 : value) / 32768;
                }
            }
            const source = context.createBufferSource();
            source.buffer = buffer;
            if (active) source.connect(context.destination);
            if (mix) source.connect(mix);
            const now = context.currentTime;
            while (pending.length && pending[0].end <= now) pending.shift();
            if (end < now + 0.002) end = now + lead;
            source.start(end);
            if (mix) hasAudio = true;
            end += count / rate;
            pending.push({source, end});
            return true;
        }
    };
}

// A single outstanding file or clipboard action belongs to Theater.
// Selecting a file can blur the game, so only an explicit discard or a
// new action invalidates it. Late callbacks cannot replace a newer result.
function replayIO() {
    let ticket = 0, notice = "", picker, reader;
    function discardReplay() {
        ++ticket;
        notice = "";
        picker?.remove();
        picker = undefined;
        if (reader && reader.readyState === FileReader.LOADING) reader.abort();
        reader = undefined;
        return true;
    }
    function finish(id, event, value = "") {
        if (id !== ticket) return;
        discardReplay();
        notice = JSON.stringify({event, value});
    }
    return {
        discardReplay,
        replayEvent() {
            const result = notice;
            notice = "";
            return result;
        },
        chooseReplay() {
            discardReplay();
            if (navigator.userActivation?.isActive === false) return false;
            const id = ticket;
            const input = document.createElement("input");
            picker = input;
            input.type = "file";
            input.accept = ".orbit,.json,application/json";
            input.hidden = true;
            input.oncancel = () => finish(id, "cancel");
            input.onchange = () => {
                if (id !== ticket) return;
                const file = input.files?.[0];
                if (!file) return finish(id, "cancel");
                const supported = /\.(orbit|json)$/i.test(file.name) || file.type === "application/json";
                if (input.files.length !== 1 || !supported) return finish(id, "unavailable");
                if (file.size > 1000000) return finish(id, "tooLarge");
                if (!file.size) return finish(id, "file");
                try {
                    const read = new FileReader();
                    reader = read;
                    read.onabort = read.onerror = () => finish(id, "unavailable");
                    read.onload = () => finish(id, "file", read.result.slice(read.result.lastIndexOf(",") + 1));
                    read.readAsDataURL(file);
                } catch { finish(id, "unavailable"); }
            };
            document.body.append(input);
            try {
                if (input.showPicker) input.showPicker();
                else input.click();
                return true;
            } catch {
                discardReplay();
                return false;
            }
        },
        copyReplay(fragment) {
            discardReplay();
            if (fragment.length > 16384) return false;
            const take = /^#take1\.[A-Za-z0-9_-]+={0,2}\.(0|[1-9]\d{0,4})$/.exec(fragment);
            if (!take || Number(take[1]) > 36000) return false;
            const id = ticket;
            const url = new URL(location.href);
            url.search = "";
            url.hash = fragment;
            const manual = () => finish(id, "manual", url.href);
            try {
                navigator.clipboard.writeText(url.href).then(() => finish(id, "copied"), manual);
            } catch { manual(); }
            return true;
        }
    };
}
