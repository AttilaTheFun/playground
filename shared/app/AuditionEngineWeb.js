// Host-only Isomer service. User projects never receive this dependency.
export function createAuditionService() {
    let context, active;
    const buffers = [];
    function silence(voice) {
        if (!voice) return;
        if (active === voice) active = null;
        const { source, gain } = voice;
        const now = context.currentTime;
        if (context.state === "running") {
            const level = gain.gain.value;
            gain.gain.cancelScheduledValues(now);
            gain.gain.setValueAtTime(level, now);
            gain.gain.linearRampToValueAtTime(0, now + 0.003);
            source.stop(now + 0.003);
        } else {
            source.stop();
            source.disconnect();
            gain.disconnect();
        }
    }
    // Don't let a suspended loop start playing again on a new device.
    // Tell the visible waveform to retain its playhead. Device time has
    // stopped, so waiting for another tick could resume the old sound.
    function watchOutput(output) {
        let running = output.state === "running";
        function interrupt() {
            if (context !== output || !active || active.ended) return;
            silence(active);
            window.dispatchEvent(new Event("shaker-audition-pause"));
        }
        output.addEventListener("statechange", () => {
            if (running && output.state !== "running") interrupt();
            running = output.state === "running";
        });
        output.addEventListener("sinkchange", interrupt);
    }
    return {
        play(id, slot, pcm, rate, channels, offset, loop, switching) {
            try {
                if (!context || context.state === "closed") {
                    context = new (globalThis.AudioContext || globalThis.webkitAudioContext)({ latencyHint: "interactive" });
                    watchOutput(context);
                }
                // Resume before leaving the original gesture. Never start
                // a source from the completion of a previous resume.
                const resumed = context.resume();
                if (pcm.length) {
                    const frames = pcm.length / (2 * channels);
                    const buffer = context.createBuffer(channels, frames, rate);
                    const samples = new DataView(pcm.buffer, pcm.byteOffset, pcm.byteLength);
                    for (let c = 0; c < channels; c++) {
                        const output = buffer.getChannelData(c);
                        for (let f = 0; f < frames; f++) {
                            output[f] = samples.getInt16((f * channels + c) * 2, true) / 32768;
                        }
                    }
                    buffers[slot] = buffer;
                }
                const buffer = buffers[slot];
                const source = context.createBufferSource();
                const gain = context.createGain();
                source.buffer = buffer;
                source.loop = loop;
                source.connect(gain);
                gain.connect(context.destination);
                const start = context.currentTime;
                // Hand over the audio clock at this instant, including time
                // used to bring the new PCM across the Wasm boundary. Only
                // explicit version changes retain the previous position.
                if (switching && active?.id === id && !active.failed &&
                    active.source.loop === loop && active.buffer.length === buffer.length &&
                    active.buffer.sampleRate === rate) {
                    const frame = active.offset + (start - active.start) * rate;
                    offset = loop ? frame % buffer.length : Math.min(frame, buffer.length);
                }
                silence(active);
                const voice = { id, source, gain, start, offset, buffer, requested: performance.now() };
                source.onended = () => {
                    source.disconnect();
                    gain.disconnect();
                    voice.ended = true;
                };
                gain.gain.setValueAtTime(0, start);
                gain.gain.linearRampToValueAtTime(1, start + Math.min(0.003, buffer.duration / 4));
                source.start(start, offset / rate);
                active = voice;
                resumed.catch(() => { voice.failed = true; });
                return true;
            } catch {
                return false;
            }
        },
        position(id) {
            const voice = active;
            if (voice?.id !== id || voice.failed || context.state === "closed") return -2;
            if (voice.ended) return -1;
            if (context.state !== "running" && performance.now() - voice.requested > 2500) return -2;
            const { buffer, start, offset, source } = voice;
            const frame = Math.floor(offset + (context.currentTime - start) * buffer.sampleRate);
            return source.loop ? frame % buffer.length : Math.min(frame, buffer.length);
        },
        stop(id) {
            if (active?.id !== id) return;
            if (active.ended) active = null;
            else silence(active);
        },
    };
}
