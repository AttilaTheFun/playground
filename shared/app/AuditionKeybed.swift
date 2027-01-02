#if canImport(ShakerMedia) && (os(WASI) || os(iOS) || os(macOS) || os(Linux))
import ShakerMedia
import SwiftUI

struct Keybed: View {
    let width: CGFloat
    let short: Bool
    let octave: Int
    let active: Set<Int>
    let hit: (String) -> Void
    let pointer: (String, Int32, Bool) -> Void
    #if os(Linux) || os(macOS)
    @State private var previous: String?
    @GestureState private var dragging = false

    private func releasePointer() {
        if let previous { pointer(previous, 1, false) }
        previous = nil
    }
    #endif
    private static let whites = ["KeyA", "KeyS", "KeyD", "KeyF", "KeyG", "KeyH",
                                 "KeyJ", "KeyK", "KeyL", "Semicolon", "Quote"]
    private static let sharps: [Int: String] = [1: "KeyW", 2: "KeyE", 4: "KeyT", 5: "KeyY",
                                                6: "KeyU", 8: "KeyO", 9: "KeyP"]
    private var narrow: Bool { width < 480 }
    private var count: Int { narrow ? 8 : 11 }
    private var height: CGFloat { short ? 112 : (narrow ? 132 : 168) }
    private var step: CGFloat { max(1, width - 8) / CGFloat(count) }

    private func key(at point: CGPoint) -> String? {
        let position = point.x / step
        guard position >= 0, position < CGFloat(count), point.y >= 0, point.y < height else { return nil }
        let sharp = position.rounded()
        if point.y < height * 0.605, abs(position - sharp) <= 0.31, Int(sharp) < count,
           let code = Self.sharps[Int(sharp)] { return code }
        return Self.whites[Int(position)]
    }

    static func name(_ pitch: Int, full: Bool = true) -> String {
        let names = ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"]
        return names[pitch % 12] + (full || pitch % 12 == 0 ? String(pitch / 12 - 1) : "")
    }

    private func cap(_ code: String) -> String {
        switch code {
        case "Semicolon": ";"
        case "Quote": "'"
        default: String(code.suffix(1))
        }
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            HStack(spacing: 0) {
                ForEach(0..<count, id: \.self) { index in
                    key(Self.whites[index], black: false).frame(width: step, height: height)
                }
            }
            ForEach(1..<count, id: \.self) { i in
                if let code = Self.sharps[i] {
                    key(code, black: true)
                        .position(x: step * CGFloat(i), y: height * 0.303)
                }
            }
        }
        .frame(width: max(1, width - 8), height: height, alignment: .topLeading)
        #if os(iOS)
        .overlay { PianoTouches(key: key(at:), action: pointer).accessibilityHidden(true) }
        #elseif os(Linux) || os(macOS)
        .overlay {
            Color.clear.contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .updating($dragging) { _, active, _ in active = true }
                    .onChanged { gesture in
                        let next = key(at: gesture.location)
                        guard next != previous else { return }
                        if let previous { pointer(previous, 1, false) }
                        previous = next
                        if let next { pointer(next, 1, true) }
                    }
                    .onEnded { _ in releasePointer() })
                // A cancelled drag resets GestureState without onEnded.
                .onChange(of: dragging) { _, active in if !active { releasePointer() } }
                .onDisappear { releasePointer() }
                .accessibilityHidden(true)
        }
        #endif
        .padding(4)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(red: 0.13, green: 0.13, blue: 0.16)))
        #if os(WASI)
        .accessibilityIdentifier("piano-keys")
        #endif
    }

    private func key(_ code: String, black: Bool) -> some View {
        let pitch = InstrumentPerformance.pitch(for: code, octave: octave) ?? 60
        let ringing = active.contains(pitch)
        let dark = Color(red: 0.12, green: 0.12, blue: 0.15)
        let face = ringing ? Color.accentColor : (black ? dark : Color.white)
        let label = ringing || black ? Color.white : dark
        let fill = black ? Color.black : Color(red: 0.71, green: 0.71, blue: 0.77)
        let length = black ? height * 0.605 : height
        return Button { hit(code) } label: {
            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 5).fill(ringing ? face : fill)
                RoundedRectangle(cornerRadius: 5).fill(face)
                    .padding(.bottom, ringing ? 0 : (black ? 6 : 4))
                VStack(spacing: 4) {
                    if !narrow {
                        Text(cap(code)).font(.system(size: 15, weight: .bold, design: .monospaced))
                    }
                    if !black || narrow || step >= 48 {
                        Text(Self.name(pitch, full: false))
                            .font(.system(size: narrow ? 13 : 12, weight: .semibold))
                            .foregroundColor(label.opacity(narrow || ringing ? 1 : 0.75))
                            .lineLimit(1).minimumScaleFactor(0.72)
                    }
                }.padding(.bottom, (ringing || short) ? 6 : 12).foregroundColor(label)
            }
            .frame(width: black ? step * 0.62 : max(1, step - 2), height: length)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("piano-key-" + code)
        .accessibilityLabel("Play " + Self.name(pitch))
        .accessibilityValue(Text(ringing ? "Playing" : ""))
    }
}

#if os(iOS)
import UIKit

// One touch per finger so simultaneous chords, glides and cancellation
// have the same semantics on a phone as independent pointers on the web.
private struct PianoTouches: UIViewRepresentable {
    let key: (CGPoint) -> String?
    let action: (String, Int32, Bool) -> Void

    func makeUIView(context: Context) -> Surface {
        let surface = Surface()
        surface.isMultipleTouchEnabled = true
        return surface
    }

    func updateUIView(_ view: Surface, context: Context) {
        view.key = key
        view.action = action
    }

    final class Surface: UIView {
        var key: ((CGPoint) -> String?)?
        var action: ((String, Int32, Bool) -> Void)?
        private var contacts = [UITouch: Int32]()
        private var notes = [Int32: String]()
        private var nextID: Int32 = 0

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            for touch in touches {
                nextID &+= 1
                contacts[touch] = nextID
            }
            touchesMoved(touches, with: event)
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
            for touch in touches {
                guard let id = contacts[touch] else { continue }
                let note = key?(touch.location(in: self))
                guard note != notes[id] else { continue }
                if let old = notes[id] { action?(old, id, false) }
                notes[id] = note
                if let note { action?(note, id, true) }
            }
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
            for touch in touches {
                guard let id = contacts.removeValue(forKey: touch),
                      let note = notes.removeValue(forKey: id) else { continue }
                action?(note, id, false)
            }
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
            touchesEnded(touches, with: event)
        }
    }
}
#endif
#endif
