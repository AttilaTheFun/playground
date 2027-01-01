#if canImport(SwiftUI)
import Foundation
import ShakerEditor
import ShakerMedia
import SwiftUI

public extension ReconstructSound {
    /// The same configuration controls appear in a standalone ToolPanel
    /// and in the editor's waveform and keyboard comparison.
    @MainActor var body: some View { ReconstructionDetail(detail: detail) }
}

private struct ReconstructionDetail: View {
    let detail: SpectralSound.Detail
    @Environment(\.toolContext) private var context

    var body: some View {
        if let settings = context.configuration(for: ReconstructSound.self) {
            Picker("Detail", selection: Binding(get: { settings.wrappedValue.detail }, set: { next in
                guard settings.wrappedValue.detail != next else { return }
                settings.wrappedValue.detail = next
            })) {
                ForEach(SpectralSound.Detail.allCases, id: \.self) { level in
                    Text(level.rawValue.capitalized).tag(level)
                }
            }.pickerStyle(.segmented)
        } else {
            Text(verbatim: detail.rawValue.capitalized)
        }
    }
}
#endif
