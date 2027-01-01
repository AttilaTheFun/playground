// A small simulator app, built by audio-session.sh with the production audio
// drivers. Drive the actual SwiftUI appearance and notification callbacks.
import AVFoundation
import Combine
import Foundation
import ShakerMedia
import SwiftUI

@main struct AudioSessionProbe: App {
    var body: some Scene { WindowGroup { ProbeView() } }
}

private struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

@MainActor private final class Playback {
    let player = AuditionEngine()
    let piano = PianoOutput()
    var frames = 0
    var playerError: String?
    var stops = 0
    var engineStops = 0
    var messages: [String] = []

    func log(_ message: String) {
        messages.append(message)
        let url = URL.documentsDirectory.appending(path: "report.txt")
        try? (messages.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    func stop() {
        stops += 1
        player.stop()
        piano.stop()
    }
}

@MainActor private struct ProbeView: View {
    @Environment(\.scenePhase) private var phase
    @State private var started = false
    @State private var playerOpen = false
    @State private var pianoOpen = false
    @State private var output = Playback()

    var body: some View {
        VStack {
            Text("Shaker audio check")
            if playerOpen {
                Text("Player").modifier(AuditionLifecycle { output.stop() })
                    .onDisappear { output.player.stop() }
            }
            if pianoOpen {
                Text("Piano").modifier(AuditionLifecycle { output.stop() })
                    .onDisappear { output.piano.close() }
            }
        }
        .onChange(of: phase, initial: true) { _, next in
            guard next == .active, !started else { return }
            started = true
            Task {
                do {
                    try await test()
                    output.log("PASS")
                } catch { output.log("FAIL \(error)") }
            }
        }
    }

    private func wait(_ message: String, until ready: () -> Bool) async throws {
        let limit = ContinuousClock.now + .seconds(4)
        while !ready() {
            if let error = output.playerError { throw Failure(error) }
            guard ContinuousClock.now < limit else { throw Failure(message) }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    private func route(_ reason: AVAudioSession.RouteChangeReason) {
        let session = AVAudioSession.sharedInstance()
        NotificationCenter.default.post(name: AVAudioSession.routeChangeNotification, object: session, userInfo: [
            AVAudioSessionRouteChangeReasonKey: reason.rawValue,
            AVAudioSessionRouteChangePreviousRouteKey: session.currentRoute,
        ])
    }

    private func interruption(_ type: AVAudioSession.InterruptionType) {
        NotificationCenter.default.post(name: AVAudioSession.interruptionNotification,
                                        object: AVAudioSession.sharedInstance(), userInfo: [
            AVAudioSessionInterruptionTypeKey: type.rawValue,
            AVAudioSessionInterruptionOptionKey: UInt(0),
        ])
    }

    private func startupEvents() {
        route(.categoryChange)
        route(.newDeviceAvailable)
        interruption(.ended)
        NotificationCenter.default.post(name: .AVAudioEngineConfigurationChange, object: AVAudioEngine())
    }

    private func test() async throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.soloAmbient, mode: .default)
        let samples = (0..<44_100).map { Int16(120 * sin(Double($0) * .pi * 880 / 44_100)) }
        let audio = try PCMBuffer(sampleRate: 44_100, channels: 1, samples: samples)
        output.log("Opening player")
        playerOpen = true
        try await wait("No mixed playback session") {
            session.category == .playback && session.categoryOptions.contains(.mixWithOthers)
        }
        let playerStops = output.stops
        output.player.play(audio, from: 0, loop: 0..<audio.frameCount) { frame in
            output.frames = max(frame, output.frames)
        } ended: { error in output.playerError = error ?? "First Play ended unexpectedly" }
        startupEvents()
        try await wait("First Play did not advance") { output.frames > 4_410 }
        guard output.stops == playerStops, output.playerError == nil else { throw Failure("First Play cut off") }
        output.log("First Play continued after category change, output added and interruption ended")

        pianoOpen = true
        try await Task.sleep(for: .milliseconds(150))
        playerOpen = false
        try await Task.sleep(for: .milliseconds(150))
        guard session.category == .playback else { throw Failure("Player close deactivated the piano") }
        output.log("Piano kept the shared session")
        let voice = try SampleInstrument(buffer: audio, rootFrequency: 440)
        let keyStops = output.stops
        try await output.piano.prepare([voice], level: 0.05) { code, _, _ in
            if code == "Blur" { output.stop() }
            return false
        }
        let start = output.piano.now
        guard output.piano.play(pitch: 69, version: 0, at: start) else { throw Failure("First key rejected") }
        startupEvents()
        try await wait("Piano render callback did not advance") { output.piano.now > start + 0.1 }
        guard output.stops == keyStops else { throw Failure("First key cut off") }
        output.log("First piano attack survived startup and unrelated engine notification")

        for reason in [AVAudioSession.RouteChangeReason.oldDeviceUnavailable, .noSuitableRouteForCategory] {
            let before = output.stops
            route(reason)
            try await wait("Output loss ignored") { output.stops > before }
        }
        let before = output.stops
        interruption(.began)
        try await wait("Interruption ignored") { output.stops > before }
        output.log("Both output loss events and interruption began stopped playback")
        output.piano.close()
        try await checkEngine()
        pianoOpen = false
        try await wait("Initial session category was not restored") { session.category == .soloAmbient }
        output.log("Closing the last view restored the original session")
    }

    private func checkEngine() async throws {
        let engine = AVAudioEngine()
        _ = engine.mainMixerNode
        try engine.start()
        let token = AuditionLifecycle.watch(engine) { output.engineStops += 1 }
        defer { token.cancel(); engine.stop() }
        NotificationCenter.default.post(name: .AVAudioEngineConfigurationChange, object: engine)
        try await Task.sleep(for: .milliseconds(100))
        guard output.engineStops == 0 else { throw Failure("Running engine stopped its own key") }
        engine.stop()
        NotificationCenter.default.post(name: .AVAudioEngineConfigurationChange, object: AVAudioEngine())
        try await Task.sleep(for: .milliseconds(100))
        guard output.engineStops == 0 else { throw Failure("Unrelated engine stopped playback") }
        NotificationCenter.default.post(name: .AVAudioEngineConfigurationChange, object: engine)
        try await wait("Stopped piano engine ignored") { output.engineStops > 0 }
        output.log("Only the stopped engine's own configuration change interrupted the piano")
    }
}
