#if canImport(ShakerMedia) && (os(iOS) || os(macOS))
import AVFoundation
import Combine
import SwiftUI

/// Losing the key window does not always change the app's scene phase.
/// Route notifications can arrive on the audio service's own thread.
@MainActor struct AuditionLifecycle: ViewModifier {
    @Environment(\.scenePhase) private var phase
    @Environment(\.appearsActive) private var active
    #if os(iOS)
    @State private var owner = UUID()
    #endif
    let stop: @MainActor () -> Void

    init(_ stop: @escaping @MainActor () -> Void) { self.stop = stop }

    func body(content: Content) -> some View {
        content
            .onChange(of: phase) { _, next in if next != .active { stop() } }
            .onChange(of: active) { _, active in if !active { stop() } }
            #if os(iOS)
            .onAppear { AuditionSession.shared.open(owner) }
            .onDisappear { AuditionSession.shared.close(owner) }
            .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)
                .receive(on: DispatchQueue.main)) { notice in
                    guard let value = notice.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                          AVAudioSession.InterruptionType(rawValue: value) == .began else { return }
                    stop()
                }
            .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)
                .receive(on: DispatchQueue.main)) { notice in
                    guard let value = notice.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                          let reason = AVAudioSession.RouteChangeReason(rawValue: value) else { return }
                    // Opening our own session can post categoryChange. Adding
                    // a new output is also safe while the engine keeps running.
                    if reason == .oldDeviceUnavailable || reason == .noSuitableRouteForCategory { stop() }
                }
            #endif
    }

    /// The waveform uses AVAudioPlayer, so only the piano observes an
    /// engine. Check after the startup or route transition has completed.
    static func watch(_ engine: AVAudioEngine, stopped: @escaping @MainActor () -> Void) -> AnyCancellable {
        NotificationCenter.default.publisher(for: .AVAudioEngineConfigurationChange, object: engine)
            .receive(on: DispatchQueue.main)
            .sink { [weak engine] _ in
                guard let engine, !engine.isRunning else { return }
                stopped()
            }
    }
}

#if os(iOS)
/// A waveform and keyboard may overlap during a transition or in separate
/// windows. Restore the previous configuration only after the last one closes.
@MainActor private final class AuditionSession {
    static let shared = AuditionSession()
    private var owners: Set<UUID> = []
    private var restore: (() -> Void)?
    private var release: Task<Void, Never>?

    func open(_ owner: UUID) {
        release?.cancel()
        release = nil
        owners.insert(owner)
        guard restore == nil else { return }
        let session = AVAudioSession.sharedInstance()
        let category = session.category, mode = session.mode
        let policy = session.routeSharingPolicy, options = session.categoryOptions
        do {
            try session.setCategory(.playback, mode: .default, options: .mixWithOthers)
        } catch { return }
        // Even when another app prevents activation now, the next explicit
        // Play can activate the session, and we still owe the user a restore.
        try? session.setActive(true)
        restore = {
            guard session.category == .playback, session.mode == .default,
                  session.categoryOptions == .mixWithOthers else { return }
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            try? session.setCategory(category, mode: mode, policy: policy, options: options)
        }
    }

    func close(_ owner: UUID) {
        guard owners.remove(owner) != nil, owners.isEmpty, restore != nil else { return }
        // Let the player's short fade and the keyboard's teardown finish
        // before deactivating. A replacement pane can take over meanwhile.
        release = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(50))
            guard !Task.isCancelled, let self, owners.isEmpty else { return }
            restore?()
            restore = nil
            release = nil
        }
    }
}
#endif
#endif
