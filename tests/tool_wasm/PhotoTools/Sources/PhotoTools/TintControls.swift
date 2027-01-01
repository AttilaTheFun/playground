#if canImport(SwiftUI)
import ShakerEditor
import ShakerMedia
import SwiftUI

// Linked packages can replace the standard inspector with any SwiftUI
// content. The portable host generates its own from the same @Editable fields.
extension Tint {
    @MainActor public var body: some View { TintControls() }
}

private struct TintControls: View {
    @Environment(\.toolContext) private var preview

    var body: some View {
        if let tool = preview.configuration(for: Tint.self) {
            VStack {
                Text("Fade to Gray")
                Slider(value: tool.amount, in: 0...1)
                if let image = preview.input(for: Tint.self) {
                    Text(verbatim: "\(image.width) × \(image.height)")
                }
            }
        }
    }
}
#endif
