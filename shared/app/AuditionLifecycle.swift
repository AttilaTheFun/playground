#if canImport(ShakerMedia) && (os(iOS) || os(macOS))
import AVFoundation
import Combine
import SwiftUI

/// Losing the key window does not always change the app's scene phase.
/// Route notifications can arrive on the audio service's own thread.
@MainActor struct AuditionLifecycle: ViewModifier {
    @Environment(\.scenePhase) private var phase
    @Environment(\.appearsActive) private var active
    let stop: @MainActor () -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: phase) { _, next in if next != .active { stop() } }
            .onChange(of: active) { _, active in if !active { stop() } }
            .onReceive(NotificationCenter.default.publisher(for: .AVAudioEngineConfigurationChange)
                .receive(on: DispatchQueue.main)) { _ in stop() }
            #if os(iOS)
            .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)
                .receive(on: DispatchQueue.main)) { _ in stop() }
            .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)
                .receive(on: DispatchQueue.main)) { _ in stop() }
            #endif
    }
}
#endif
