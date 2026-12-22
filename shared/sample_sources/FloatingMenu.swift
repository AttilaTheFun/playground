import SwiftUI

/// A menu floated above a box by its alignment guide, as AgentUI's composer
/// floats its slash commands: the box sits at the bottom of the screen, and
/// the menu opens upward over the space above it, drawn above the rest and
/// taking the taps. Upright or on its side, the menu has room. The words at
/// the top say which was picked. Opened with ISO_OPEN_APP=floatingmenu.
struct FloatingMenuScreen: View {
    @State private var picked = "none"

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("picked=\(picked)")
                .font(.title3)
            Text("The commands float above the box, as a composer's do. Pick one.")
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            RoundedRectangle(cornerRadius: 12)
                .fill(Color.gray.opacity(0.2))
                .frame(height: 44)
                .overlay(alignment: .leading) {
                    Text("/ commands")
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12)
                }
                .overlay(alignment: .topLeading) {
                    VStack(alignment: .leading, spacing: 0) {
                        Button("/compact") { picked = "/compact" }
                            .padding(.horizontal, 12).padding(.vertical, 10)
                        Button("/goal") { picked = "/goal" }
                            .padding(.horizontal, 12).padding(.vertical, 10)
                    }
                    .frame(width: 200, alignment: .leading)
                    .background(Color.yellow.opacity(0.9), in: RoundedRectangle(cornerRadius: 12))
                    .alignmentGuide(.top) { $0[.bottom] + 6 }
                    .accessibilityIdentifier("floating-menu")
                }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .navigationTitle("Floating Menu")
    }
}
