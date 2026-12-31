#if canImport(SwiftUI) && canImport(Metal)
import SwiftUI
import Foundation

struct PlanetInspector: View {
    let editor: FlightEditor
    let width: CGFloat
    let code: () -> Void
    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 6) {
                SmallButton(editor.traveler ? "Traveler" : String(describing: editor.planet).capitalized + "  ›",
                            highlight: true) {
                    editor.end()
                    if editor.traveler { editor.traveler = false }
                    else { editor.planet = PlanetID(rawValue: (editor.planet.rawValue + 1) % PlanetID.allCases.count) ?? .meadow }
                }
                SmallButton(editor.traveler ? "Planet" : "Traveler") { editor.end(); editor.traveler.toggle() }
                Spacer(minLength: 0)
                SmallButton("Done") { editor.end(); editor.visible = false }
            }
            if editor.traveler {
                row(.walkSpeed, "Run", "m/s")
                row(.jumpSpeed, "Jump", "m/s")
                row(.steering, "Steer", "m/s²")
                row(.toolPower, "Field", "m/s²")
            } else {
                row(.gravity, "Gravity", "m/s²")
                row(.spin, "Spin", "rad/s")
                if editor.planet != .eclipse {
                    row(.orbitPeriod, "Period", "s")
                    row(.orbitRadius, "Orbit", "m")
                }
            }
            HStack(spacing: 8) {
                #if os(WASI)
                SmallButton("Swift", highlight: true, code)
                #else
                Text("LIVE").tracking(1.4).font(.system(size: 10, weight: .bold)).foregroundColor(Paint.sea)
                #endif
                Spacer(minLength: 0)
                SmallButton("Undo") { editor.applyHistory(back: true) }.opacity(editor.canUndo ? 1 : 0.46)
                SmallButton("Redo") { editor.applyHistory(back: false) }.opacity(editor.canRedo ? 1 : 0.46)
            }
        }.frame(width: width - 26).padding(13).background(Paint.night.opacity(0.94)).cornerRadius(24)
            .onDisappear { editor.end() }
    }

    private func row(_ key: FlightTuning.Property, _ name: String, _ units: String) -> some View {
        let limits = key.range
        let number = editor.read(key)
        let text = String(format: key == .spin ? "%.3f" : "%.1f", Double(number))
        return HStack(spacing: 6) {
            Text(name).font(.system(size: 13, weight: .semibold)).foregroundColor(Paint.cream)
                .frame(width: 54, alignment: .leading)
            Slider(value: Binding(get: { Double(editor.read(key)) }, set: { editor.adjust(key, value: Float($0)) }),
                   in: Double(limits.lowerBound)...Double(limits.upperBound),
                   onEditingChanged: { if $0 { editor.begin(key) } else { editor.end() } })
                .accessibilityLabel(key == .orbitRadius ? "Orbit radius" : name)
            Text(text + " " + units).font(.system(size: 12, weight: .bold)).foregroundColor(Paint.sea)
                .frame(width: 84, alignment: .trailing)
        }.frame(width: width - 26, height: 34)
    }
}
#endif
