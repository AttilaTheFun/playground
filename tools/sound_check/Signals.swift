import Foundation
import ShakerMedia

/// Isolated signals with different shapes, phase, partial spacing and channels.
/// The analyzer only receives the resulting PCM. It never imports these types.
enum Signals {
    typealias Partial = SpectralSound.Partial

    static func make(_ emit: (String, PCMBuffer) throws -> Void) throws {
        func tone(_ name: String, _ wave: Waveform, _ hz: Double, _ seconds: Double) throws {
            let value = AudioInput.tone(frequency: hz, duration: seconds, wave: wave)
            try emit(name, value.render([]))
        }
        func bank(_ name: String, _ partials: [Partial], rate: Int = 48_000, frames: Int = 48_001) throws {
            let channels = partials.contains(where: { $0.channel > 0 }) ? 2 : 1
            let value = SpectralSound(sampleRate: rate, frames: frames, channels: channels, partials: partials)
            try emit(name, value.render())
        }

        try tone("ramped-sine", .sine, 436.29, 0.823)
        try tone("ramped-triangle", .triangle, 261.63, 0.591)
        try tone("ramped-square", .square, 329.63, 0.713)
        try bank("phase-offset", [.init(frequency: 183.75, gain: 0.375, phase: 1.13)], rate: 32_000, frames: 24_579)
        try bank("octave", [
            .init(frequency: 247.1, gain: 0.4), .init(frequency: 494.2, gain: 0.2, phase: -0.31)
        ])
        try bank("odd-harmonics", [
            .init(frequency: 181.25, gain: 0.5), .init(frequency: 543.75, gain: 0.15),
            .init(frequency: 906.25, gain: 0.075)
        ], rate: 44_100, frames: 51_817)
        try bank("bright-harmonics", [
            .init(frequency: 312.7, gain: 0.33), .init(frequency: 625.4, gain: 0.17, phase: -1.7),
            .init(frequency: 938.1, gain: 0.11, phase: 0.4), .init(frequency: 1250.8, gain: 0.075),
            .init(frequency: 1563.5, gain: 0.05, phase: 0.77)
        ])
        try bank("inharmonic", [
            .init(frequency: 231.04, gain: 0.3, phase: 0.3), .init(frequency: 682.99, gain: 0.24, phase: 0.7),
            .init(frequency: 1166.7, gain: 0.12, phase: -1.53)
        ], rate: 48_000, frames: 39_170)
        try bank("beating", [
            .init(frequency: 389, gain: 0.37), .init(frequency: 393.5, gain: 0.32, phase: 0.5)
        ], frames: 61_635)
        try bank("stereo-detune", [
            .init(frequency: 432, gain: 0.31, phase: 0.12), .init(frequency: 436.2, gain: 0.55, phase: -2, channel: 1)
        ], rate: 44_100, frames: 49_651)
        // Harder non-stationary controls, always reported separately.
        try bank("extra-chirp", [.init(frequency: 220, gain: 0.4, phase: 0.2, pitch: [.init(0, 1), .init(1, 2.5)])])
        try bank("extra-envelope", [.init(frequency: 415.2, gain: 0.5, envelope: [
            .init(0, 0), .init(0.02, 1), .init(0.17, 0.6), .init(0.8, 0.6), .init(1, 0)
        ])])
    }
}
