#if canImport(SwiftUI) && canImport(Metal)
import SwiftUI
import Foundation

struct PlanetInspector: View {
    let editor: FlightEditor
    let width: CGFloat
    let compactHeight: CGFloat?
    let code: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let compactHeight {
                // Keep the exits beside Pause, outside the scrolling controls.
                HStack(spacing: 6) {
                    source
                    done
                }.background(Paint.night.opacity(0.94)).cornerRadius(21)
                ScrollView { controls }
                    .frame(width: width - 16, height: max(1, compactHeight - 62))
                    .padding(8).background(Paint.night.opacity(0.94)).cornerRadius(20)
            } else {
                controls.frame(width: width - 26).padding(13).background(Paint.night.opacity(0.94)).cornerRadius(24)
            }
        }.onDisappear { editor.end() }
    }

    private var done: some View {
        SmallButton("Done") { editor.end(); editor.visible = false }
    }

    private var source: some View {
        #if os(WASI)
        SmallButton("Swift", highlight: true, code)
        #else
        Text("LIVE").tracking(1.4).font(.system(size: 10, weight: .bold)).foregroundColor(Paint.sea)
        #endif
    }

    private var controls: some View {
        let inset: CGFloat = compactHeight == nil ? 12 : 7
        return VStack(spacing: 4) {
            HStack(spacing: 6) {
                SmallButton(editor.traveler ? "Traveler" : String(describing: editor.planet).capitalized + "  ›",
                            highlight: true, inset: inset) {
                    editor.end()
                    if editor.traveler { editor.traveler = false }
                    else { editor.planet = PlanetID(rawValue: (editor.planet.rawValue + 1) % PlanetID.allCases.count) ?? .meadow }
                }
                SmallButton(editor.traveler ? "Planet" : "Traveler", inset: inset) { editor.end(); editor.traveler.toggle() }
                Spacer(minLength: 0)
                if compactHeight == nil { done }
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
                if compactHeight == nil { source }
                Spacer(minLength: 0)
                SmallButton("Undo") { editor.applyHistory(back: true) }.opacity(editor.canUndo ? 1 : 0.46)
                SmallButton("Redo") { editor.applyHistory(back: false) }.opacity(editor.canRedo ? 1 : 0.46)
            }
        }
    }

    @ViewBuilder private func row(_ key: FlightTuning.Property, _ name: String, _ units: String) -> some View {
        let limits = key.range
        let number = editor.read(key)
        let text = String(format: key == .spin ? "%.3f" : "%.1f", Double(number))
        let label = Text(name).font(.system(size: 13, weight: .semibold)).foregroundColor(Paint.cream)
        let value = Text(text + " " + units).font(.system(size: 12, weight: .bold)).foregroundColor(Paint.sea)
        let slider = Slider(value: Binding(get: { Double(editor.read(key)) }, set: { editor.adjust(key, value: Float($0)) }),
                            in: Double(limits.lowerBound)...Double(limits.upperBound),
                            onEditingChanged: { if $0 { editor.begin(key) } else { editor.end() } })
            .accessibilityLabel(key == .orbitRadius ? "Orbit radius" : name)
        if compactHeight != nil {
            VStack(spacing: 0) {
                HStack {
                    label
                    Spacer()
                    value
                }
                slider.frame(height: 34)
            }.frame(width: width - 16)
        } else {
            HStack(spacing: 6) {
                label.frame(width: 54, alignment: .leading)
                slider
                value.frame(width: 84, alignment: .trailing)
            }.frame(width: width - 26, height: 34)
        }
    }
}
#endif
