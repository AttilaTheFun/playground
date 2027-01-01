import Foundation
import ShakerMedia
import Testing

@Test func allSyntheticSignalsReplayExactly() throws {
    try withScratch { scratch in
        let input = scratch.appendingPathComponent("signals")
        try run(["signals", input.path])
        let names: Set<String> = [
            "ramped-sine", "ramped-square", "ramped-triangle", "phase-offset",
            "octave", "odd-harmonics", "bright-harmonics", "inharmonic",
            "beating", "stereo-detune", "extra-chirp", "extra-envelope",
        ]
        for detail in SpectralSound.Detail.allCases {
            try benchmark(input, detail: detail.rawValue, names: names, exact: true)
        }
    }
}

@Test func compareCommandChecksIdentitySilenceAndSamplePosition() throws {
    try withScratch { scratch in
        func wav(_ name: String, _ samples: [Int16]) throws -> String {
            let file = scratch.appendingPathComponent(name + ".wav")
            try PCMBuffer(sampleRate: 16_000, channels: 1, samples: samples).wav().write(to: file)
            return file.path
        }
        func compare(_ first: String, _ second: String) throws -> Score {
            try JSONDecoder().decode(Score.self, from: run([first, second]))
        }
        let silence = try wav("silent", [0, 0, 0])
        let impulse = try wav("one impulse", [0, 3, 0])
        let shifted = try wav("shifted", [0, 0, 3])
        for file in [silence, impulse] {
            let score = try compare(file, file)
            #expect(score.exact && score.differentSamples == 0 && score.score == 1)
            #expect(score.addedNoise.score == 1 && score.match == 1)
        }
        #expect(try compare(silence, impulse).score == 0)
        #expect(try compare(impulse, silence).score == 0)
        #expect(try compare(impulse, silence).match == 0)
        let moved = try compare(impulse, shifted)
        #expect(!moved.exact && moved.differentSamples == 2 && moved.score == 0)
        let invalid = scratch.appendingPathComponent("broken.wav")
        try Data("bad data".utf8).write(to: invalid)
        for args in [[impulse], [invalid.path, impulse], [impulse, try wav("short", [0, 3])]] {
            let error = try run(args, status: 2)
            #expect(String(decoding: error, as: UTF8.self).hasPrefix("sound_check: "))
        }
    }
}
