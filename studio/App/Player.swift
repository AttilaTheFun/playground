#if os(WASI)
import Foundation
import ShakerDocument
import ShakerScene
import SwiftUI

private struct Preview: Decodable {
    let scene: String
    let frame: Presentation.Framing?
    let tap: Presentation.Tap?
    let sound: Bool
}

private func readPresentation() async throws -> Data {
    guard let service = profiles else { throw SceneError.invalidDocument }
    let text = try await service.presentation()
    return Data(text.utf8)
}

extension Session {
    func preparePlayer(_ mode: String) async throws {
        let data = try await readPresentation()
        switch mode {
        case "published":
            let value = try JSONDecoder().decode(Presentation.self, from: data)
            guard value.document.sources.isEmpty, value.document.generatedScene == nil, value.document.drafts == nil
            else { throw SceneError.invalidDocument }
            try value.document.preflight()
            try replace(value.document)
            framing = value.framing
            tap = value.tap
            sound = value.sound
        case "preview":
            let query = try JSONDecoder().decode(Preview.self, from: data)
            guard let preset = ScenePreset.allCases.first(where: {
                $0 != .swift && $0.rawValue.lowercased().replacingOccurrences(of: " ", with: "-") == query.scene
            }) else { throw SceneError.invalidDocument }
            preset.open(in: self)
            guard failure.isEmpty else { throw SceneError.invalidDocument }
            framing = query.frame ?? framing
            tap = query.tap ?? .play
            sound = query.sound
        default: throw SceneError.invalidDocument
        }
        select(nil)
        inPlayer = true
    }
}

struct Player: View {
    let session: Session
    @State private var lighting = false

    var body: some View {
        VStack(spacing: 0) {
            Viewport(session: session, showHandles: false)
            if !session.failure.isEmpty {
                Text(session.failure).foregroundColor(Ink.amber).lineLimit(2)
            }
            if lighting {
                HStack {
                    Text("Light")
                    Slider(value: Binding(get: { session.brightness }, set: { value in
                        session.brightness = value
                        session.attempt { try session.refresh() }
                    }), in: 0.1...2.5)
                    Button("Reset") {
                        session.brightness = 1
                        session.attempt { try session.refresh() }
                    }
                }.padding(.horizontal, 16).frame(height: 48)
            }
            if session.hasTimeline {
                HStack(spacing: 10) {
                    Button(session.playing ? "Pause" : session.elapsed >= session.duration ? "Replay" : "Play") {
                        session.toggle()
                    }.frame(width: 70, height: 44)
                    Slider(value: Binding(get: { Double(session.elapsed) }, set: { session.slideTo(Float($0)) }),
                        in: 0...Double(session.duration)).accessibilityLabel("Playhead")
                    Text(number(session.elapsed) + " s").font(.system(size: 13, design: .monospaced))
                }.padding(.horizontal, 12).frame(height: 48)
            }
            HStack(spacing: 14) {
                Button("Light") { lighting.toggle() }
                Button("−") { session.zoom(1.22) }.frame(width: 44, height: 44)
                Button("+") { session.zoom(0.82) }.frame(width: 44, height: 44)
                Button("Reset View") { session.resetView() }
            }.frame(height: 48)
        }.background(Ink.backdrop).foregroundColor(Ink.text)
    }
}
#endif
