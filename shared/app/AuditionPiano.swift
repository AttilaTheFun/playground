#if canImport(ShakerMedia)
import Foundation
#if os(iOS) || os(macOS)
import UniformTypeIdentifiers
#endif
import ShakerMedia
import SwiftUI

/// Keep the take while navigating between the recordings. Audio nodes and
/// key listeners belong to the on-screen instrument only.
@MainActor final class PianoSession {
    var performance = InstrumentPerformance()
    var version = 0
    var volume = 0.72
}

#if os(WASI) || os(iOS) || os(macOS) || os(Linux)
private struct PianoTuning: Equatable, Sendable {
    var root: Int?
    var sustain = false
}

@MainActor struct Piano: View {
    let labels: [String]
    let buffers: [PCMBuffer]
    let scores: [Double?]
    let knownPitch: Double?
    let sustain: Bool
    let width: CGFloat
    let short: Bool
    let session: PianoSession
    @Binding var version: Int

    @State private var output = PianoOutput()
    @State private var keys = InstrumentPerformance()
    @State private var level = 0.72
    @State private var playingFrom: Double?
    @State private var elapsed = 0.0
    @State private var hasAttack = false
    @State private var starts = [Int: Double]()
    @State private var issue: String?
    @State private var notice: String?
    @State private var tuning = PianoTuning()
    @State private var detected: Double?
    @State private var ready = false
    @State private var loops = Set<Int>()
    @State private var semanticID: Int32 = 0
    @State private var playingVersion = 0
    #if os(macOS) || os(iOS)
    @FocusState private var focused: Bool
    @State private var file: MediaOutputFile?
    @State private var exporting = false
    #endif

    private var narrow: Bool { width < 530 }
    private var pad: CGFloat { short ? 8 : (narrow ? 6 : 16) }
    private var playing: Bool { playingFrom != nil }
    private var tracking: Bool { playing || (keys.isRecording && hasAttack) }
    private var length: Double {
        keys.take.reduce(0.0) { max($0, $1.start + max(0.025, $1.duration)) }
    }
    private var display: Set<Int> {
        var active = keys.held
        if playing {
            for note in keys.take where elapsed >= note.start && elapsed < note.start + max(note.duration, 0.05) {
                active.insert(note.pitch)
            }
        }
        return active
    }

    var body: some View {
        VStack(spacing: short ? 7 : (narrow ? 12 : 16)) {
            VStack(spacing: short ? 7 : 12) {
                if short {
                    HStack(spacing: 12) {
                        versions
                        parameters.frame(width: width * 0.47)
                    }
                    if knownPitch == nil { rootControls }
                } else {
                    if labels.count > 1 { versions }
                    if knownPitch == nil { rootControls }
                    parameters
                }
                Keybed(width: width - 2 * pad, short: short, octave: keys.octave, active: display, hit: activate) {
                    code, id, down in
                    #if os(macOS) || os(iOS)
                    if down { focused = true }
                    #endif
                    _ = input(code, id, down)
                }
                .disabled(!ready)
                if let issue { Text(issue).font(.caption).foregroundColor(.red).accessibilityIdentifier("piano-error") }
                else if !ready { ProgressView("Tuning instrument…") }
                else if !short || knownPitch == nil { caption }
            }
            .padding(pad).frame(width: width).background(PianoPanel())
            recorder
        }
        #if os(WASI)
        // The browser routes shortcuts by region. On Apple platforms a
        // stack identifier would replace the keys' and recorder's own IDs.
        .accessibilityIdentifier("piano-instrument")
        #elseif os(Linux)
        .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { output.keyboard.focus.region = $0 }
        #endif
        #if os(macOS) || os(iOS)
        .focusable()
        .focused($focused)
        .onKeyPress(phases: .all) { press($0) }
        .onChange(of: focused) { _, active in if !active { reset() } }
        .modifier(AuditionLifecycle { reset() })
        .fileExporter(isPresented: $exporting, document: file, contentType: .swiftSource,
                      defaultFilename: "Take") { result in
            file = nil
            do { notice = "Saved " + (try result.get()).lastPathComponent }
            catch { notice = error.localizedDescription }
        }
        #endif
        .onAppear {
            keys = session.performance
            level = session.volume
            #if os(macOS) || os(iOS)
            focused = true
            #endif
        }
        .task(id: tuning) { await connect() }
        .onChange(of: version) { _, next in retimbre(next) }
        .onDisappear {
            reset()
            session.performance = keys
            session.volume = level
            output.close()
        }
        .task(id: tracking) {
            // The device schedules notes. A redraw only moves the UI.
            while tracking && !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(40)) } catch { return }
                if tracking { tick() }
            }
        }
    }

    @ViewBuilder private var versions: some View {
        if labels.count == 4 && width < 364 {
            versions(0..<2)
            versions(2..<4)
        } else {
            versions(labels.indices)
        }
    }

    private func versions(_ range: Range<Int>) -> some View {
        HStack(spacing: 6) {
            ForEach(range, id: \.self) { index in
                let active = version == index
                let score = scores[index].map { AuditionLevels.percent($0) }
                Button { select(index) } label: {
                    VStack(spacing: 3) {
                        Text(labels[index]).font(.system(size: narrow ? 14 : 15, weight: .semibold))
                        Text(score ?? "Reference").font(.system(size: 12)).monospacedDigit()
                            .foregroundColor(active ? .accentColor : .secondary)
                    }
                    .lineLimit(1).minimumScaleFactor(0.65)
                    .frame(maxWidth: .infinity).frame(height: short ? 44 : 52)
                    .foregroundColor(active ? .accentColor : .primary)
                    .background(RoundedRectangle(cornerRadius: 9)
                        .fill(active ? Color.accentColor.opacity(0.14) : Color.secondary.opacity(0.085)))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityIdentifier("piano-version-\(index)")
                .accessibilityValue(Text(active ? "Selected" : ""))
            }
        }
    }

    private var parameters: some View {
        let showsVolume = width >= 348
        let compactSliderWidth = max(56, min(135, width - (showsVolume ? 274 : 216)))
        return HStack(spacing: narrow || short ? 6 : 10) {
            changeOctave(-1)
            Text("Octave \(keys.octave)").font(.system(size: 14, weight: .semibold)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.75)
                .accessibilityIdentifier("piano-octave")
            changeOctave(1)
            Spacer(minLength: 4)
            if showsVolume {
                Text("Volume").font(.system(size: 12, weight: .medium)).foregroundColor(.secondary)
                    .lineLimit(1)
            }
            Slider(value: Binding(get: { level }, set: { value in
                level = value
                output.volume(value)
            }), in: 0...1)
            .frame(width: short ? max(46, width * 0.47 - 232) : (narrow ? compactSliderWidth : 146))
            .accessibilityLabel("Instrument volume")
            .accessibilityIdentifier("piano-level")
        }
    }

    private func changeOctave(_ direction: Int) -> some View {
        stepButton(direction, label: "octave", id: "octave") { keys.setOctave(keys.octave + direction) }
            .disabled(!InstrumentPerformance.octaves.contains(keys.octave + direction))
    }

    private var caption: some View {
        let current = display.sorted().map { Keybed.name($0) }.joined(separator: "   ")
        let empty = narrow ? "Tap or slide to play" : "A–L for white keys   ·   W E T Y U O P for black keys   ·   0–8 for octave"
        return Text(current.isEmpty ? empty : current)
            .font(.system(size: 13, weight: current.isEmpty ? .regular : .semibold))
            .foregroundColor(current.isEmpty ? .secondary : .accentColor)
            .lineLimit(1).minimumScaleFactor(0.76).frame(height: 18)
            .accessibilityIdentifier("piano-notes")
    }

    private var recorder: some View {
        let recording = keys.isRecording
        let description = recording ? (hasAttack ? "Recording" : "Ready") : (playing ? "Playing" : "Take")
        let count = recording && !hasAttack ? 0 : keys.take.count
        let duration = tracking ? elapsed : (recording ? 0 : length)
        let status = Text(description).font(.system(size: 16, weight: .semibold))
            .foregroundColor(recording ? .red : .primary)
            .accessibilityIdentifier("take-state")
        let countText = Text("\(count) " + (count == 1 ? "note" : "notes") + "   ·   " + Self.decimal(duration) + " s")
            .font(.system(size: short ? 12 : 13)).monospacedDigit().foregroundColor(.secondary)
            .accessibilityIdentifier("take-time")
        let strip = TakeStrip(notes: keys.take, openNotes: keys.openNotes, position: elapsed, duration: length,
                              recording: recording, active: tracking, short: short)
        return VStack(spacing: 12) {
            if short {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) { status; countText }
                        .frame(width: 134, alignment: .leading)
                    strip
                    controls.frame(width: width * 0.48)
                }
            } else {
                HStack(spacing: 8) {
                    status
                    Spacer(minLength: 0)
                    countText
                }
                strip
                controls
            }
            if !narrow && (!short || knownPitch == nil) {
                Text("R   Record or finish      Space   Play or stop      ↑ ↓   Switch version      Esc   Stop all")
                    .font(.system(size: 13)).foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
            }
            if let limit = keys.reachedLimit {
                Text(limit == .duration
                     ? "Recording stopped at 60 seconds."
                     : "Recording stopped at 512 notes.")
                    .font(.caption).accessibilityIdentifier("take-limit")
            }
            if let notice {
                Text(verbatim: notice).font(.caption).accessibilityIdentifier("take-saved")
            }
            Text("Record up to 60 seconds or 512 notes. Save your take as Swift before recording again or closing.")
                .font(.system(size: 12)).foregroundColor(.secondary).multilineTextAlignment(.center)
        }
        .padding(pad).frame(width: width).background(PianoPanel())
    }

    private var controls: some View {
        let recording = keys.isRecording
        let count = keys.take.count
        return HStack(spacing: 8) {
            control("record", recording ? "Stop" : "Record", recording ? "stop.fill" : "circle.fill",
                    color: .red, enabled: ready, action: record)
            control("play", playing ? "Stop" : "Play", playing ? "stop.fill" : "play.fill",
                    color: .accentColor, enabled: ready && !recording && count > 0, action: play)
            control("save", "Swift", "arrow.down.circle", color: .primary, enabled: !recording && count > 0) {
                save()
            }
            .accessibilityLabel("Save Take as Swift")
        }
    }

    private func control(_ id: String, _ label: String, _ icon: String, color: Color,
                         enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 13))
                Text(label).font(.system(size: 14, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.85)
            }
            .foregroundColor(enabled ? color : .secondary)
            .frame(maxWidth: .infinity).frame(height: narrow ? 44 : 42)
            .background(RoundedRectangle(cornerRadius: 9).fill((enabled ? color : Color.secondary).opacity(0.1)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(!enabled)
        .accessibilityIdentifier("take-" + id)
    }
}

private extension Piano {
    func connect() async {
        guard !Task.isCancelled, !buffers.isEmpty, labels.count == buffers.count,
              labels.count == scores.count, buffers.indices.contains(version) else { return }
        issue = nil
        ready = false
        reset()
        output.close()
        let tuning = tuning
        let loop = knownPitch == nil ? tuning.sustain : sustain
        let job = Task.detached(priority: .userInitiated) { [knownPitch, detected, buffers] in
            let estimate = knownPitch ?? detected ?? SampleInstrument.estimatePitch(in: buffers[0])
            let root = tuning.root.map(SampleInstrument.frequency(of:)) ?? estimate ?? SampleInstrument.frequency(of: 60)
            let voices = try buffers.map { buffer in
                try Task.checkCancellation()
                return try SampleInstrument(buffer: buffer, rootFrequency: root, sustain: loop)
            }
            return (estimate, voices)
        }
        do {
            let (estimate, voices) = try await withTaskCancellationHandler {
                try await job.value
            } onCancel: { job.cancel() }
            try Task.checkCancellation()
            guard tuning == self.tuning else { return }
            detected = estimate
            loops = Set(voices.indices.filter { voices[$0].loop != nil })
            try await output.prepare(voices, level: level, action: input)
            playingVersion = version
            ready = true
        } catch {
            guard !Task.isCancelled else { return }
            output.close()
            #if os(iOS) || os(macOS)
            if let missing = error as? PianoOutputUnavailable {
                issue = missing.localizedDescription
                return
            }
            #endif
            issue = "Couldn’t start the keyboard. Check the audio output and try again."
        }
    }

    func reset() {
        keys.panic(at: max(0, output.now))
        starts.removeAll()
        playingFrom = nil
        hasAttack = false
        elapsed = 0
        output.stop()
    }

    func failed() {
        reset()
        issue = "Audio is unavailable. Check the audio output and reopen the keyboard."
    }

    func tick() {
        let now = output.now
        guard now >= 0 else { failed(); return }
        if let from = playingFrom {
            elapsed = max(0, now - from)
            if elapsed >= length + output.fade {
                playingFrom = nil
                elapsed = 0
            }
        } else if keys.isRecording {
            let position = keys.advanceRecording(to: now)
            if keys.isRecording { elapsed = position }
            else { hasAttack = false; elapsed = 0 }
        }
    }

    func record() {
        notice = nil
        if keys.isRecording {
            keys.finish(at: output.now)
            hasAttack = false
            elapsed = 0
        } else {
            reset()
            keys.record()
        }
    }

    func play() {
        guard !keys.isRecording, !keys.take.isEmpty else { return }
        if playing {
            reset()
        } else {
            reset()
            let anchor = output.now + 0.035
            playingFrom = anchor
            schedule(from: anchor, version: playingVersion)
        }
    }

    func schedule(from anchor: Double, version: Int) {
        let now = output.now
        guard now >= 0 else { failed(); return }
        for (index, event) in keys.take.enumerated() {
            let start = anchor + event.start
            let age = max(0, now - start)
            let hold = max(0.025, event.duration) - age
            if hold <= 0 { continue }
            guard output.play(pitch: event.pitch, version: version, at: start, voice: 1_000 + index,
                              elapsed: age, hold: hold) else { failed(); return }
        }
    }

    /// Change the sound beneath the same take, without adding a second
    /// attack to its event list or moving the playback clock.
    func select(_ index: Int) {
        // The selection is available even while the audio output is tuning.
        guard labels.indices.contains(index), !ready || index != playingVersion else { return }
        version = index
        retimbre(index)
    }

    func retimbre(_ index: Int) {
        guard ready, playingVersion != index, labels.indices.contains(index) else { return }
        session.version = index
        playingVersion = index
        output.stop()
        let now = output.now
        for (pitch, time) in starts {
            guard output.play(pitch: pitch, version: index, at: now, elapsed: max(0, now - time))
            else { failed(); return }
        }
        if let anchor = playingFrom { schedule(from: anchor, version: index) }
    }

    // A semantic button activation from VoiceOver or a focused key.
    func activate(_ code: String) {
        semanticID &-= 1
        let id = semanticID
        _ = input(code, id, true)
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(240))
            _ = input(code, id, false)
        }
    }

    func input(_ code: String, _ pointer: Int32, _ down: Bool) -> Bool {
        if code == "Blur" || code == "Defocus" { reset(); return false }
        guard ready else { return false }
        if pointer == 0 {
            switch code {
            case "ArrowUp", "ArrowDown":
                if down { select(playingVersion + (code == "ArrowUp" ? -1 : 1)) }
                return true
            case "KeyR": if down { record() }; return true
            case "Space": if down { play() }; return true
            case "Escape": if down { reset() }; return true
            case "Digit0", "Digit1", "Digit2", "Digit3", "Digit4", "Digit5", "Digit6", "Digit7", "Digit8":
                if down { keys.press(code, at: output.now) }
                return true
            default: break
            }
        }
        guard let pitch = InstrumentPerformance.pitch(for: code, octave: keys.octave) else { return false }
        let time = output.now
        guard time >= 0 else { failed(); return true }
        if down {
            let play = pointer == 0 ? keys.press(code, at: time) :
                keys.press(pointer: Int(pointer), pitch: pitch, at: time)
            if let play {
                starts[play] = time
                if keys.isRecording { hasAttack = true }
                if !output.play(pitch: play, version: playingVersion, at: time) { failed() }
            }
        } else {
            let lift = pointer == 0 ? keys.release(code, at: time) :
                keys.release(pointer: Int(pointer), at: time)
            if let lift {
                starts[lift] = nil
                output.lift(lift)
            }
        }
        return true
    }
}

private extension Piano {
    static func decimal(_ value: Double) -> String {
        let cents = Int((value * 100).rounded())
        return "\(cents / 100)." + (cents % 100 < 10 ? "0" : "") + "\(cents % 100)"
    }

    var rootControls: some View {
        let hertz = tuning.root.map(SampleInstrument.frequency(of:)) ?? detected ?? SampleInstrument.frequency(of: 60)
        let pitch = max(0, min(127, Int((69 + 12 * log2(hertz / 440)).rounded())))
        let label = tuning.root == nil ? (detected == nil ? "Assumed" : "Detected") : "Root"
        let value = "\(label) \(Self.decimal(hertz)) Hz"
        let warning = tuning.sustain && !loops.contains(playingVersion) && ready
        let subtitle = Text(verbatim: warning ? value + " · No steady loop" : value)
            .font(.caption).foregroundColor(.secondary)
        let split = width < 364
        let hold = Toggle("Sustain", isOn: $tuning.sustain)
            .frame(width: narrow ? 132 : 124).accessibilityIdentifier("piano-sustain")
        return VStack(spacing: 4) {
            HStack(spacing: narrow ? 6 : 10) {
                rootStep(pitch, by: -1)
                Text(Keybed.name(pitch)).font(.system(size: 14, weight: .semibold)).monospacedDigit()
                    .frame(minWidth: 28).accessibilityIdentifier("piano-root")
                rootStep(pitch, by: 1)
                Button("Auto") { tuning.root = nil }.disabled(tuning.root == nil)
                    .accessibilityIdentifier("piano-root-auto")
                if !narrow { subtitle }
                Spacer(minLength: 2)
                if !split { hold }
            }
            .lineLimit(1)
            if split {
                HStack(spacing: 6) { hold; Spacer(minLength: 0); subtitle }
            } else if narrow {
                subtitle
            }
        }
        .font(.callout)
        .disabled(!ready || keys.isRecording || playing)
    }

    func rootStep(_ pitch: Int, by direction: Int) -> some View {
        stepButton(direction, label: "root note", id: "piano-root") { tuning.root = pitch + direction }
            .disabled(!(0...127).contains(pitch + direction))
    }

    func stepButton(_ direction: Int, label: String, id: String, action: @escaping () -> Void) -> some View {
        let target: CGFloat = narrow ? (width < 276 ? 36 : 44) : 34
        return Button(action: action) {
            Image(systemName: direction < 0 ? "minus" : "plus")
                .font(.system(size: 13, weight: .semibold)).frame(width: 34, height: 34)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.12)))
                .frame(width: target, height: narrow ? 44 : 34)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel((direction < 0 ? "Lower " : "Raise ") + label)
        .accessibilityIdentifier(id + (direction < 0 ? "-down" : "-up"))
    }

    #if os(macOS) || os(iOS)
    func press(_ event: KeyPress) -> KeyPress.Result {
        guard focused else { return .ignored }
        if event.phase != .up && !event.modifiers.intersection([.command, .control, .option]).isEmpty {
            return .ignored
        }
        let code: String
        switch event.key {
        case .upArrow: code = "ArrowUp"
        case .downArrow: code = "ArrowDown"
        case .space: code = "Space"
        case .escape: code = "Escape"
        default:
            let character = String(event.key.character)
            switch character {
            case "0"..."8": code = "Digit" + character
            case "r", "R": code = "KeyR"
            default: code = character
            }
        }
        if event.phase == .repeat {
            let known = InstrumentPerformance.pitch(for: code, octave: keys.octave) != nil
                || ["KeyR", "Space", "Escape", "ArrowUp", "ArrowDown"].contains(code)
            return known ? .handled : .ignored
        }
        return input(code, 0, event.phase == .down) ? .handled : .ignored
    }
    #endif

    func save() {
        do {
            let source = try keys.swiftSource()
            #if os(WASI)
            guard output.save(source) else { throw MediaFailure.invalidSource }
            notice = "Downloaded Take.swift"
            #elseif os(macOS) || os(iOS)
            file = MediaOutputFile(bytes: Data(source.utf8))
            exporting = true
            #else
            let directory = try FileManager.default.url(for: .downloadsDirectory, in: .userDomainMask,
                                                        appropriateFor: nil, create: true)
            var destination = directory.appendingPathComponent("Take.swift")
            var number = 2
            while FileManager.default.fileExists(atPath: destination.path), number < 10_000 {
                destination = directory.appendingPathComponent("Take \(number).swift")
                number += 1
            }
            try Data(source.utf8).write(to: destination, options: .withoutOverwriting)
            notice = "Saved " + destination.path
            #endif
        } catch { notice = error.localizedDescription }
    }
}

private struct PianoPanel: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        RoundedRectangle(cornerRadius: 16)
            .fill(scheme == .dark ? Color(red: 0.12, green: 0.125, blue: 0.15) : Color.white)
    }
}
#endif
#endif
