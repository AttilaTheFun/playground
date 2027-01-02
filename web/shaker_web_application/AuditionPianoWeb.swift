#if os(WASI) && canImport(ShakerMedia)
import Foundation
import IsomerFFI
import ShakerMedia
import SwiftUI

@ExportedEnum
public enum AuditionPianoKey: String { case auditionPiano }

/// Only host audio and input events cross this boundary. Tuning, note
/// lifetimes, release times, recording and the performance live in Swift.
@ExportedInterface(namespace: "shaker_audio")
public protocol AuditionPianoService {
    func connect(id: Int32, action: @escaping (String, Int32, Bool) -> Bool) -> Bool
    func prepare(id: Int32, slot: Int32, pcm: [UInt8], rate: Int32, channels: Int32,
                 loopStart: Double, loopEnd: Double, gain: Double) -> Bool
    func volume(id: Int32, level: Double)
    func time(id: Int32) -> Double
    func strike(id: Int32, slot: Int32, voice: Int32, speed: Double, at: Double,
                elapsed: Double, hold: Double, fade: Double) -> Bool
    func release(id: Int32, voice: Int32, fade: Double)
    func silence(id: Int32)
    func disconnect(id: Int32)
    func downloadNotes(source: String) -> Bool
}

@MainActor final class PianoOutput {
    private static var next: Int32 = 0
    private let id: Int32
    private let service: (any AuditionPianoService)?
    private var root = 440.0
    private(set) var fade = 0.18

    init() {
        Self.next &+= 1
        id = Self.next
        service = (dependencies[AuditionPianoKey.auditionPiano] as? () -> any AuditionPianoService)?()
            ?? dependencies[AuditionPianoKey.auditionPiano] as? any AuditionPianoService
    }

    var now: Double { service?.time(id: id) ?? -1 }
    func volume(_ amount: Double) { service?.volume(id: id, level: amount) }
    func stop() { service?.silence(id: id) }
    func close() { service?.disconnect(id: id) }

    func prepare(_ instruments: [SampleInstrument], level: Double,
                 action: @escaping @MainActor (String, Int32, Bool) -> Bool) async throws {
        try Task.checkCancellation()
        guard let first = instruments.first else { throw MediaFailure.invalidAudio }
        guard let service, service.connect(id: id, action: { code, pointer, down in
            MainActor.assumeIsolated { action(code, pointer, down) }
        }) else { throw MediaFailure.invalidAudio }
        root = first.rootFrequency
        fade = instruments.map(\.release).max() ?? 0.32
        volume(level)
        for (i, instrument) in instruments.enumerated() {
            let audio = instrument.buffer
            let rate = Double(audio.sampleRate)
            let bytes = audio.samples.withUnsafeBytes { Array($0) }
            guard service.prepare(id: id, slot: Int32(i), pcm: bytes, rate: Int32(audio.sampleRate),
                                  channels: Int32(audio.channels),
                                  loopStart: Double(instrument.loop?.lowerBound ?? 0) / rate,
                                  loopEnd: Double(instrument.loop?.upperBound ?? 0) / rate,
                                  gain: instrument.gain) else { throw MediaFailure.invalidAudio }
        }
    }

    func play(pitch: Int, version: Int, at start: Double, voice: Int? = nil,
              elapsed: Double = 0, hold: Double = -1) -> Bool {
        let hertz = SampleInstrument.frequency(of: pitch)
        return service?.strike(id: id, slot: Int32(version), voice: Int32(voice ?? pitch), speed: hertz / root,
                               at: start, elapsed: elapsed, hold: hold, fade: fade) == true
    }

    func lift(_ pitch: Int) { service?.release(id: id, voice: Int32(pitch), fade: fade) }
    func save(_ source: String) -> Bool { service?.downloadNotes(source: source) == true }
}
#endif
