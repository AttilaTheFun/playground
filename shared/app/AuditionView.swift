#if canImport(ShakerMedia)
import ShakerMedia
import SwiftUI

/// Compare aligned versions of a recording without changing the source.
/// Give the view a new identity when replacing the recording.
@MainActor struct AuditionView: View {
    #if os(WASI) || os(Linux)
    @State private var keyboard = AuditionKeyboard()
    #endif
    private let shortcuts: Bool
    private let selectedVersion: Int
    private let labels: [String]
    private let buffers: [PCMBuffer]
    private let scores: [Double?]
    private let onVersion: (Int) -> Void
    @State private var transport: AuditionTransport
    @State private var engine = AuditionEngine()
    @State private var run = 0
    @State private var levels: AuditionLevels?
    @State private var preparation = 0
    @State private var problem: String?
    @FocusState private var focused: Bool

    init(labels: [String], buffers: [PCMBuffer], scores: [Double?],
         initialVersion: Int = 0, shortcuts: Bool = false, onVersion: @escaping (Int) -> Void = { _ in }) {
        self.shortcuts = shortcuts
        self.selectedVersion = initialVersion
        self.labels = labels
        self.buffers = buffers
        self.scores = scores
        self.onVersion = onVersion
        _transport = State(initialValue: AuditionTransport(
            sampleRate: buffers.first?.sampleRate ?? 0, frameCount: buffers.first?.frameCount ?? 0,
            versionCount: buffers.count, version: initialVersion))
    }

    private var aligned: Bool {
        !buffers.isEmpty && labels.count == buffers.count && transport.versionCount == buffers.count &&
        buffers.allSatisfy { $0.frameCount == transport.frameCount && $0.sampleRate == transport.sampleRate }
    }

    var body: some View {
        if aligned {
            VStack(spacing: 10) {
                if buffers.count > 1 {
                    VStack(spacing: 3) {
                        ForEach(buffers.indices, id: \.self) { version($0) }
                        Text("Original waveform · Square-root scale")
                            .font(.system(size: 12)).foregroundColor(.secondary)
                            .padding(.top, 5)
                    }
                }
                AuditionWaveform(
                    transport: transport,
                    peaks: levels?.peaks ?? [],
                    select: select, move: { move($0, extending: false) })
                controls.disabled(levels == nil)
                if buffers.count > 1 {
                    Text(verbatim: levels?.note ?? "Preparing levels…")
                        .font(.system(size: 13)).foregroundColor(.secondary)
                        .accessibilityIdentifier("audition-levels")
                }
                if let problem {
                    Text(verbatim: problem).font(.caption).foregroundColor(.red)
                        .accessibilityIdentifier("audition-error")
                }
            }
            #if os(WASI)
            .accessibilityIdentifier("audition-view")
            #elseif os(Linux)
            .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { keyboard.focus.region = $0 }
            #endif
            #if os(macOS) || os(iOS)
            .focusable()
            .focused($focused)
            .modifier(AuditionLifecycle { pause() })
            #endif
            .onKeyPress { handle($0) }
            .task(id: buffers) {
                guard !Task.isCancelled else { return }
                preparation &+= 1
                let ticket = preparation
                if transport.isPlaying { pause() }
                levels = nil
                guard let ready = try? await AuditionLevels.prepare(buffers),
                      !Task.isCancelled, ticket == preparation else { return }
                levels = ready
            }
            .onAppear {
                if shortcuts { focused = true }
                #if os(WASI) || os(Linux)
                keyboard.start(receiveKey)
                #endif
            }
            .onChange(of: selectedVersion) { _, version in
                if version != transport.version { change { $0.switchVersion(to: version) } }
            }
            .onDisappear {
                preparation &+= 1
                #if os(WASI) || os(Linux)
                keyboard.stop()
                #endif
                pause()
            }
        } else {
            Text("Choose versions with the same sample rate and length.").font(.callout)
        }
    }

    private func score(_ index: Int) -> String {
        guard scores.indices.contains(index), let value = scores[index], value.isFinite else {
            return index == 0 ? "Reference" : "Unscored"
        }
        return AuditionLevels.score(value)
    }

    private func version(_ index: Int) -> some View {
        let selected = index == transport.version
        let detail = score(index)
        return Button {
            change { $0.switchVersion(to: index) }
        } label: {
            HStack(spacing: 9) {
                Circle()
                    .stroke(selected ? Color.accentColor : Color.secondary, lineWidth: 1.5)
                    .frame(width: 16, height: 16)
                    .overlay {
                        if selected { Circle().fill(Color.accentColor).frame(width: 10, height: 10) }
                    }
                Text(verbatim: labels[index])
                    .font(.system(size: 15, weight: selected ? .semibold : .regular)).lineLimit(1)
                Spacer(minLength: 2)
                Text(verbatim: detail)
                    .font(.system(size: 14)).monospacedDigit()
                    .foregroundColor(selected ? .primary : .secondary)
                    .lineLimit(1).layoutPriority(1)
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(selected ? Color.accentColor.opacity(0.15) : Color.secondary.opacity(0.07))
            .cornerRadius(9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: labels[index]))
        .accessibilityValue(Text(verbatim: selected ? "Selected, " + detail : detail))
        .accessibilityIdentifier("audition-version-\(index)")
    }

    private var controls: some View {
        HStack(spacing: 7) {
            Button {
                change { $0.togglePlayback() }
            } label: {
                action(transport.isPlaying ? "Pause" : "Play", primary: true)
            }
            .accessibilityIdentifier("audition-play")
            Button { restart(shift: false) } label: { action("Restart") }
                .accessibilityIdentifier("audition-restart")
            Button { clear() } label: { action("Clear") }
                .disabled(transport.selection == nil)
                .accessibilityLabel("Clear Selection")
                .accessibilityIdentifier("audition-clear")
        }
        .buttonStyle(.plain)
    }

    private func action(_ title: String, primary: Bool = false) -> some View {
        Text(verbatim: title)
            .font(.system(size: 14, weight: .semibold))
            .lineLimit(1).minimumScaleFactor(0.8)
            .padding(.horizontal, 6)
            .frame(minWidth: 58, maxWidth: .infinity, minHeight: 44)
            .background(primary ? Color.accentColor.opacity(0.22) : Color.secondary.opacity(0.11))
            .cornerRadius(9)
            .contentShape(Rectangle())
    }

    private func pause() {
        run &+= 1
        transport.pause()
        engine.stop()
    }

    private func receiveKey(_ code: String, _ down: Bool, _ shift: Bool) -> Bool {
        if code == "Blur" { pause(); return false }
        guard shortcuts, down else { return false }
        let equivalent: KeyEquivalent
        switch code {
        case " ", "Space": equivalent = .space
        case "ArrowUp": equivalent = .upArrow
        case "ArrowDown": equivalent = .downArrow
        case "ArrowLeft": equivalent = .leftArrow
        case "ArrowRight": equivalent = .rightArrow
        case "Escape": equivalent = .escape
        default: return false
        }
        if case .handled = handle(equivalent, shift: shift) { return true }
        return false
    }

    private func handle(_ key: KeyPress) -> KeyPress.Result {
        guard focused, key.phase == .down,
              key.modifiers.intersection([.command, .option, .control]).isEmpty else { return .ignored }
        return handle(key.key, shift: key.modifiers.contains(.shift))
    }

    private func handle(_ key: KeyEquivalent, shift: Bool) -> KeyPress.Result {
        guard levels != nil else { return .ignored }
        switch key {
        case .space: restart(shift: shift)
        case .upArrow: step(-1)
        case .downArrow: step(1)
        case .leftArrow: move(-1, extending: shift)
        case .rightArrow: move(1, extending: shift)
        case .escape:
            guard transport.selection != nil else { return .ignored }
            clear()
        default: return .ignored
        }
        return .handled
    }

    private func select(_ start: Int, _ end: Int) {
        change { $0.select(from: start, to: end) }
    }

    private func move(_ direction: Int, extending: Bool) {
        let step = max(1, (transport.sampleRate + 10) / 20)
        change { $0.move(by: direction * step, extending: extending) }
    }

    private func step(_ direction: Int) {
        change { $0.stepVersion(by: direction) }
    }

    private func clear() {
        change { $0.seek(to: $0.playhead) }
    }

    private func restart(shift: Bool) {
        change(retrigger: true) { $0.space(shift: shift) }
    }

    private func change(retrigger: Bool = false, _ operation: (inout AuditionTransport) -> Void) {
        focused = true
        let previous = transport
        var next = previous
        operation(&next)
        guard retrigger || previous != next else { return }
        problem = nil
        transport = next
        if previous.version != next.version { onVersion(next.version) }
        if previous.isPlaying || next.isPlaying {
            synchronize(next, switching: previous.isPlaying && previous.version != next.version)
        }
    }

    private func synchronize(_ next: AuditionTransport, switching: Bool) {
        run &+= 1
        let active = run
        guard next.isPlaying, let levels else { engine.stop(); return }
        engine.play(levels.playback[next.version], from: next.playhead,
                    loop: next.selection, switching: switching) { frame in
            guard active == run else { return }
            // Engine reports absolute frame boundaries, including loop wraps.
            let current = transport.playhead
            if frame >= current {
                transport.advance(frames: frame - current)
            } else if let loop = transport.selection, loop.contains(frame) {
                transport.advance(frames: loop.upperBound - current + (frame - loop.lowerBound))
            }
        } ended: { error in
            guard active == run else { return }
            if let error {
                problem = error
                transport.pause()
            } else {
                transport.advance(frames: next.frameCount - transport.playhead)
                transport.pause()
            }
        }
    }
}
#endif
