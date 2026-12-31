import Foundation

/// Use the recorder, audio clock and submitted frame order seen by the
/// browser. There are no special timing hooks in the shipped player.
struct BrowserMovie {
    let page: Chrome
    let downloads: URL

    static let observe = #"""
        (() => {
            const meter = window.movieCheck = {attempts:0, stops:0, frames:0};
            const submit = GPUQueue.prototype.submit;
            GPUQueue.prototype.submit = function(...args) {
                meter.frames++;
                return submit.apply(this, args);
            };
            const start = MediaRecorder.prototype.start;
            MediaRecorder.prototype.start = function(...args) {
                meter.attempts++;
                meter.audio = this.stream.getAudioTracks().length;
                meter.active = true;
                meter.packets = meter.late = 0;
                meter.remaining = meter.draws = null;
                // A draw while the audio queue drains can hide a premature
                // frame request. Observe the request itself on browsers
                // offering manual capture of a canvas track.
                const track = this.stream.getVideoTracks()[0];
                const request = track?.requestFrame;
                meter.manual = typeof request === "function";
                meter.requested = null;
                if (meter.manual) {
                    track.requestFrame = function(...args) {
                        if (meter.active && meter.packets) meter.requested = meter.frames - frame;
                        return request.apply(this, args);
                    };
                }
                if (meter.freeze && clock) {
                    Object.defineProperty(clock, "currentTime", {value:clock.currentTime, configurable:true});
                    meter.frozen = true;
                }
                return start.apply(this, args);
            };
            const pcm = AudioBufferSourceNode.prototype.start;
            let clock, end, frame;
            AudioBufferSourceNode.prototype.start = function(...args) {
                if (this.buffer?.numberOfChannels === 2 && meter.attempts) {
                    if (meter.active) {
                        meter.packets++;
                        clock = this.context;
                        end = args[0] + this.buffer.duration;
                        frame = meter.frames;
                    } else meter.late++;
                }
                return pcm.apply(this, args);
            };
            const stop = MediaRecorder.prototype.stop;
            MediaRecorder.prototype.stop = function(...args) {
                meter.stops++;
                meter.active = false;
                if (meter.frozen) {
                    delete clock.currentTime;
                    meter.frozen = meter.freeze = false;
                    meter.recovered = true;
                }
                if (meter.packets) {
                    meter.draws = meter.frames - frame;
                    meter.remaining = Math.max(0, end - clock.currentTime);
                }
                return stop.apply(this, args);
            };
        })();
        """#

    func waitForAudio() throws {
        let ready = try page.evaluate("""
            (async () => {
                for (let i=0; i<90; i++) {
                    if (movieCheck.active && movieCheck.packets >= 2) return true;
                    await new Promise(requestAnimationFrame);
                }
                return false;
            })()
            """)
        guard ready as? Bool == true else { throw Failure("No movie audio before Finish movie") }
    }

    func checkStop(_ attempt: Int) throws {
        let status = try page.evaluate("window.movieCheck")
        guard let report = status as? Object,
              report["attempts"] as? Int == attempt, report["stops"] as? Int == attempt,
              report["audio"] as? Int == 1, report["late"] as? Int == 0,
              let packets = report["packets"] as? Int, packets > 1,
              let manual = report["manual"] as? Bool, !manual || (report["requested"] as? Int ?? 0) > 0,
              let draws = report["draws"] as? Int, draws > 0,
              let remaining = report["remaining"] as? Double, remaining < 0.000_001
        else { throw Failure("Orbit stopped before its frame or fade: \(String(describing: status).prefix(400))") }
    }

    func checkDownload() throws {
        let limit = Date().addingTimeInterval(12)
        let candidates = ["Orbit.mp4", "Orbit.webm"].map { downloads.appendingPathComponent($0) }
        while Date() < limit {
            if let file = candidates.first(where: { FileManager.default.fileExists(atPath: $0.path) }) {
                try decode(file)
                return
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
        throw Failure("Missing movie download")
    }

    private func decode(_ file: URL) throws {
        let data = try Data(contentsOf: file)
        guard !data.isEmpty else { throw Failure("Orbit saved an empty movie") }
        // Read the actual download. A nonempty MediaRecorder blob can still
        // contain silent audio or only the first frame of the viewport.
        let result = try page.evaluate(#"""
            (async () => {
                const bytes = Uint8Array.from(atob("\#(data.base64EncodedString())"), c => c.charCodeAt(0));
                const audio = new OfflineAudioContext(2, 1, 24000);
                const track = await audio.decodeAudioData(bytes.slice().buffer);
                const peaks = Array.from({length:track.numberOfChannels}, (_, i) => {
                    let max = 0;
                    for (const sample of track.getChannelData(i)) max = Math.max(max, Math.abs(sample));
                    return max;
                });
                const v = document.createElement("video");
                v.muted = true;
                v.playsInline = true;
                const url = URL.createObjectURL(new Blob([bytes], {type:"video/\#(file.pathExtension)"}));
                const canvas = document.createElement("canvas");
                canvas.width = 48;
                canvas.height = 48;
                const context = canvas.getContext("2d", {willReadFrequently:true});
                let first, frames = 0, pixels = 0;
                function sample() {
                    context.drawImage(v, 0, 0, 48, 48);
                    const image = context.getImageData(0, 0, 48, 48).data;
                    if (!first) first = image;
                    let changed = 0;
                    for (let i=0; i<image.length; i+=4) {
                        if (Math.abs(image[i+1]-first[i+1]) > 12) changed++;
                    }
                    pixels = Math.max(pixels, changed);
                    frames++;
                    v.requestVideoFrameCallback(sample);
                }
                try {
                    const complete = new Promise(resolve => {
                        v.onended = () => resolve(true);
                        v.onerror = () => resolve(false);
                        setTimeout(() => resolve(false), 12000);
                    });
                    v.requestVideoFrameCallback(sample);
                    v.src = url;
                    await v.play();
                    return {played:await complete, frames, pixels, peaks, seconds:track.duration};
                } finally {
                    v.pause();
                    URL.revokeObjectURL(url);
                }
            })()
            """#)
        guard let info = result as? Object, info["played"] as? Bool == true,
              let frames = info["frames"] as? Int, frames > 1,
              let changes = info["pixels"] as? Int, changes > 16,
              let peaks = info["peaks"] as? [Double], peaks.count == 2, peaks.allSatisfy({ $0 > 0.001 }),
              let seconds = info["seconds"] as? Double, seconds > 1
        else { throw Failure("Invalid Orbit movie: \(String(describing: result).prefix(300))") }
        print("Orbit decoded \(frames) moving frames and \(seconds)s of stereo sound from \(file.lastPathComponent).")
    }
}
