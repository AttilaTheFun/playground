#if canImport(ShakerEditor) && canImport(ShakerEditorDescription)
import ShakerEditorDescription
import SwiftUI

private struct TraceAvailability: EnvironmentKey {
    static let defaultValue = true
}

private struct SoundAvailability: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    var liveTraceEnabled: Bool {
        get { self[TraceAvailability.self] }
        set { self[TraceAvailability.self] = newValue }
    }

    var reconstructSoundEnabled: Bool {
        get { self[SoundAvailability.self] }
        set { self[SoundAvailability.self] = newValue }
    }
}

extension View {
    func availableTools(_ configuration: EditorConfiguration?) -> some View {
        let registrations = configuration?.tools ?? []
        return environment(\.liveTraceEnabled, registrations.contains(.liveTrace))
            .environment(\.reconstructSoundEnabled, registrations.contains(.reconstructSound))
    }
}
#endif
