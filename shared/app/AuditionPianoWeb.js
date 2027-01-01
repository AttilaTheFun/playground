// Low-latency Web Audio and physical key-up / multi-pointer events that
// SwiftUI on this web target does not expose yet. Each connection owns
// only the decoded buffers of the selected instrument. The listener only
// receives keys for the visible audio tool, never for a second modal.
function blocked(panel) {
    const view = document.querySelector('[data-testid="' + panel + '"]');
    if (!view || view.closest('[hidden], [inert], [aria-hidden=true]')) return true;
    const modal = [...document.querySelectorAll('dialog[open], [aria-modal=true], [role=menu], [role=listbox]')].at(-1);
    return modal && !modal.contains(view);
}

// A newly opened panel owns shortcuts until focus or a pointer moves
// elsewhere. Keep native controls reachable by Tab. The web renderer
// sometimes leaves focus on the last button after a pointer gesture.
function shortcuts(panel, options, cancel) {
    const field = "input:not([type=range]), textarea, select, [role=textbox], [role=searchbox], [role=combobox], [role=spinbutton]";
    const editing = node => node?.isContentEditable || node?.closest(field);
    let engaged = true, tabbing = false;
    const update = event => {
        if (event.type === "pointerdown") tabbing = false;
        const target = event.target;
        const inside = target instanceof Element && !editing(target) && !!target.closest(panel);
        if (engaged && !inside) cancel("Defocus");
        engaged = inside;
    };
    window.addEventListener("focusin", update, options);
    window.addEventListener("pointerdown", update, options);
    const blur = () => cancel("Blur");
    window.addEventListener("blur", e => { if (e.target === window) blur(); }, options);
    window.addEventListener("pagehide", blur, options);
    document.addEventListener("visibilitychange", () => { if (document.hidden) blur(); }, options);
    navigator.mediaDevices?.addEventListener("devicechange", blur, options);
    return event => {
        if (event.key === "Tab") { tabbing = true; return false; }
        if (!engaged || document.hidden || !document.hasFocus() || event.defaultPrevented ||
            event.isComposing || event.ctrlKey || event.metaKey || event.altKey) return false;
        const target = event.target instanceof Element ? event.target : document.activeElement;
        if (editing(target) || target?.closest("input[type=range], [role=slider]")) return false;
        if (tabbing && (event.key === " " || event.key.startsWith("Arrow")) &&
            target?.closest("button, a, [role=button], [role=tab]")) return false;
        return true;
    };
}

export function createAuditionPiano() {
    let context, master, owner, removeListeners, failure;
    const slots = [], voices = new Map(), sounding = new Set();

    function stop(voice, seconds, keyUp = false) {
        const now = context.currentTime;
        if (voices.get(voice.id) === voice) voices.delete(voice.id);
        const { source, level, start, gain } = voice;
        if (!keyUp && (context.state !== "running" || now <= start)) {
            source.stop();
            source.disconnect();
            level.disconnect();
            sounding.delete(voice);
            return;
        }
        // A fast tap can arrive and end in one render quantum. Keep the
        // scheduled attack, with the same minimum gate as take playback.
        const when = keyUp ? Math.max(now, start + 0.025) : now;
        if (voice.end <= when + seconds) return;
        const amp = level.gain;
        const held = keyUp ? gain : Math.min(gain, amp.value);
        amp.cancelScheduledValues(when);
        amp.setValueAtTime(held, when);
        voice.end = when + seconds;
        amp.linearRampToValueAtTime(0, voice.end);
        source.stop(voice.end);
    }

    function silence() {
        // Include any keys already lifted and still fading, and future
        // events queued for playback of a take.
        for (const v of sounding) stop(v, 0.008);
    }

    function wake() {
        if (context?.state !== "running") {
            const id = owner;
            context.resume().catch(() => { if (owner === id) failure = true; });
        }
    }

    function attach(action) {
        const controller = new AbortController();
        const options = { capture: true, signal: controller.signal };
        const pressed = new Set(), pointers = new Map();
        function cancel(code) {
            pressed.clear();
            pointers.clear();
            silence();
            action(code, 0, false);
        }
        const accepts = shortcuts('[data-testid^="piano-"], [data-testid^="take-"]', options, cancel);
        // A context may initially be suspended until the first gesture.
        // Only a loss of active audio interrupts an existing performance.
        let running = context.state === "running";
        context.addEventListener("statechange", () => {
            if (running && context.state !== "running") cancel("Blur");
            running = context.state === "running";
        }, options);
        context.addEventListener("sinkchange", () => cancel("Blur"), options);
        window.addEventListener("keydown", e => {
            if (!accepts(e) || blocked("piano-keys")) return;
            if (pressed.has(e.code)) { e.preventDefault(); return; }
            if (e.repeat) return;
            if (action(e.code, 0, true)) {
                wake();
                pressed.add(e.code);
                e.preventDefault();
            }
        }, options);
        window.addEventListener("keyup", e => {
            if (pressed.delete(e.code)) {
                action(e.code, 0, false);
                if (!e.ctrlKey && !e.metaKey && !e.altKey) e.preventDefault();
            }
        }, options);

        const token = e => e.pointerId + 1;
        function keyAt(x, y) {
            const selector = '[data-testid^="piano-key-"]';
            for (const el of document.elementsFromPoint(x, y)) {
                const key = el.closest(selector);
                if (key) return key.dataset.testid.slice("piano-key-".length);
            }
            return null;
        }
        function handle(e) {
            e.preventDefault();
            e.stopPropagation();
        }
        window.addEventListener("pointerdown", e => {
            if (e.button !== 0 || blocked("piano-keys")) return;
            const key = keyAt(e.clientX, e.clientY);
            if (!key) return;
            handle(e);
            wake();
            pointers.set(token(e), key);
            action(key, token(e), true);
        }, options);
        window.addEventListener("pointermove", e => {
            const id = token(e);
            if (!pointers.has(id)) return;
            const before = pointers.get(id), key = keyAt(e.clientX, e.clientY);
            handle(e);
            if (before === key) return;
            if (before) action(before, id, false);
            pointers.set(id, key);
            if (key) action(key, id, true);
        }, options);
        function lift(e) {
            const id = token(e);
            if (!pointers.has(id)) return;
            handle(e);
            const key = pointers.get(id);
            pointers.delete(id);
            if (key) action(key, id, false);
        }
        for (const kind of ["pointerup", "pointercancel", "lostpointercapture"]) {
            window.addEventListener(kind, lift, options);
        }
        window.addEventListener("pointerout", e => { if (!e.relatedTarget) lift(e); }, options);
        window.addEventListener("click", e => {
            // Keep activation by assistive technologies and the Tab key.
            if (e.detail && !blocked("piano-keys") && keyAt(e.clientX, e.clientY)) handle(e);
        }, options);
        return () => controller.abort();
    }

    function close() {
        removeListeners?.();
        removeListeners = null;
        silence();
        slots.length = 0;
        owner = null;
    }

    return {
        connect(id, action) {
            close();
            try {
                if (!context || context.state === "closed") {
                    context = new (globalThis.AudioContext || globalThis.webkitAudioContext)({ latencyHint: "interactive" });
                    master = context.createGain();
                    const ceiling = context.createDynamicsCompressor();
                    ceiling.threshold.value = -5;
                    ceiling.knee.value = 5;
                    ceiling.ratio.value = 12;
                    ceiling.attack.value = 0.002;
                    ceiling.release.value = 0.12;
                    master.connect(ceiling).connect(context.destination);
                }
                owner = id;
                failure = false;
                removeListeners = attach(action);
                return true;
            } catch {
                close();
                return false;
            }
        },
        prepare(id, slot, pcm, rate, channels, loopStart, loopEnd, gain) {
            if (owner !== id) return false;
            try {
                const buffer = context.createBuffer(channels, pcm.length / (channels * 2), rate);
                const data = new DataView(pcm.buffer, pcm.byteOffset, pcm.byteLength);
                for (let c = 0; c < channels; c++) {
                    const output = buffer.getChannelData(c);
                    for (let i = 0; i < output.length; i++) {
                        output[i] = data.getInt16(2 * (i * channels + c), true) / 32768;
                    }
                }
                slots[slot] = { buffer, loopStart, loopEnd, gain };
                return true;
            } catch { return false; }
        },
        volume(id, level) {
            if (id === owner) master.gain.setTargetAtTime(level, context.currentTime, 0.01);
        },
        time(id) {
            return owner === id && !failure && context.state !== "closed" ? context.currentTime : -1;
        },
        strike(id, slot, voice, speed, at, elapsed, hold, fade) {
            if (id !== owner || failure || !slots[slot]) return false;
            try {
                wake();
                const { buffer, loopStart, loopEnd, gain } = slots[slot];
                let offset = elapsed * speed;
                if (loopEnd && offset >= loopEnd) offset = loopStart + (offset - loopStart) % (loopEnd - loopStart);
                if (offset >= buffer.duration) return true;
                if (voices.has(voice)) stop(voices.get(voice), 0.008);
                const source = context.createBufferSource(), level = context.createGain();
                source.buffer = buffer;
                source.playbackRate.value = speed;
                if (loopEnd > loopStart) {
                    source.loop = true;
                    source.loopStart = loopStart;
                    source.loopEnd = loopEnd;
                }
                source.connect(level).connect(master);
                const start = Math.max(at, context.currentTime);
                const active = { id: voice, source, level, start, gain, end: Infinity };
                source.onended = () => {
                    if (voices.get(voice) === active) voices.delete(voice);
                    sounding.delete(active);
                    source.disconnect();
                    level.disconnect();
                };
                const amp = level.gain;
                amp.setValueAtTime(0, start);
                amp.linearRampToValueAtTime(gain, start + 0.002);
                source.start(start, offset);
                if (hold >= 0) {
                    const end = start + Math.max(0.003, hold);
                    amp.setValueAtTime(gain, end);
                    amp.linearRampToValueAtTime(0, end + fade);
                    active.end = end + fade;
                    source.stop(active.end);
                }
                voices.set(voice, active);
                sounding.add(active);
                return true;
            } catch { return false; }
        },
        release(id, voice, fade) {
            if (id === owner && voices.has(voice)) stop(voices.get(voice), fade, true);
        },
        silence(id) { if (id === owner) silence(); },
        disconnect(id) { if (id === owner) close(); },
        downloadNotes(source) {
            const url = URL.createObjectURL(new Blob([source], { type: "text/plain;charset=utf-8" }));
            try {
                const link = document.createElement("a");
                link.href = url;
                link.download = "Take.swift";
                link.click();
                return true;
            } finally {
                setTimeout(() => URL.revokeObjectURL(url), 10000);
            }
        }
    };
}

// Every waveform action runs through AuditionView's Swift key handler.
export function createAuditionKeyboard() {
    let active;
    const keys = new Set([" ", "Escape", "ArrowLeft", "ArrowRight", "ArrowUp", "ArrowDown"]);
    return {
        listen(id, action) {
            active?.controller.abort();
            const controller = new AbortController();
            const options = { capture: true, signal: controller.signal };
            window.addEventListener("shaker-audition-pause", () => action("Blur", false), options);
            const accepts = shortcuts('[data-testid="audition-view"]', options, reason => {
                if (reason === "Blur") action("Blur", false);
            });
            const handle = event => {
                if (!accepts(event) || !keys.has(event.key) || blocked("audition-view")) return;
                if (event.shiftKey && ![" ", "ArrowLeft", "ArrowRight"].includes(event.key)) return;
                if (event.repeat) { event.preventDefault(); return; }
                if (action(event.key, event.shiftKey)) event.preventDefault();
            };
            active = { id, controller };
            window.addEventListener("keydown", handle, options);
        },
        remove(id) {
            if (active?.id !== id) return;
            active.controller.abort();
            active = undefined;
        },
    };
}
