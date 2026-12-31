import Foundation
import ShakerWorld

/// The Lost Chord. Eight bars of four dotted beats, each beat split in
/// three. Each world fills some of the space left by the previous one.
/// A sixth voice completes the harmony only on the return journey.
enum LostChord {
    enum Part { case meadow, frost, tide, ember, chime, home }

    struct Note {
        let part: Part
        let key: Int
        let gain: Float
        let pan: Float
    }

    static let pulsesPerBar = 12
    static let length = pulsesPerBar * 8

    // Each row gives the bass, a resting tone, two inner voices and a
    // suspended tone. The two halves end on different suspensions.
    private static let harmony = [
        [38, 57, 62, 66, 76], [33, 59, 61, 64, 78],
        [35, 54, 62, 69, 76], [31, 55, 59, 66, 74],
        [40, 55, 62, 67, 78], [30, 57, 61, 64, 71],
        [36, 55, 59, 64, 74], [33, 52, 59, 62, 76]
    ]

    static let phrases: [[Timed<Note, Int>]] = {
        var bars = [[Timed<Note, Int>]]()
        for (i, chord) in harmony.enumerated() {
            var events = [Timed<Note, Int>]()
            func write(_ part: Part, _ pulse: Int, _ key: Int, _ gain: Float, _ pan: Float) {
                let note = Note(part: part, key: key, gain: gain, pan: pan)
                events.append(Timed(note, at: pulse))
            }
            let bass = chord[0], low = chord[1], mid = chord[2], high = chord[3], air = chord[4]
            let mirror: Float = i.isMultiple(of: 2) ? 1 : -1

            // Tuck a short answer into the long gap in every other bar.
            write(.meadow, 0, low, 0.166, -0.19)
            write(.meadow, i % 3 == 1 ? 3 : 2, high, 0.129, 0.22)
            write(.meadow, 5, mid, 0.139, 0.09)
            if i % 2 == 0 {
                write(.meadow, 8, air - 12, 0.083, -0.32)
                write(.meadow, 10, low + 12, 0.059, 0.29)
            } else {
                write(.meadow, 9, i == 7 ? mid : high, 0.096, -0.23)
            }
            write(.frost, 1, air, 0.066, 0.48 * mirror)
            write(.frost, 7, mid + 12, 0.059, -0.42 * mirror)
            if i == 2 || i == 5 { write(.frost, 11, high + 12, 0.041, 0.18) }
            write(.tide, 0, bass, 0.163, -0.06)
            write(.tide, 6, i % 2 == 0 ? bass + 12 : bass + 7, 0.090, 0.09)
            write(.ember, 0, 44, 0.153, -0.08)
            write(.ember, 4, 57, 0.051, 0.33)
            write(.ember, 6, 44, 0.120, 0.06)
            write(.ember, i % 2 == 0 ? 9 : 10, 62, 0.068, -0.29)
            write(.chime, 3, high + 12, 0.065, -0.23 * mirror)
            write(.chime, i % 3 == 0 ? 6 : 8, air, 0.059, 0.29 * mirror)
            write(.home, 0, bass + 12, 0.104, -0.35)
            write(.home, 1, mid, 0.088, 0.34)
            write(.home, 2, high, 0.071, 0.17)
            bars.append(events)
        }
        return bars
    }()

    static func frequency(_ key: Int) -> Float {
        440 * exp2(Float(key - 69) / 12)
    }

    // Short, bright upper partials disappear first, leaving a warm tail.
    static let seed = Partial(1, 1, attack: 0.013, decay: 0.76, pan: -0.09)
        .layered(with: Partial(1.004, 0.42, attack: 0.080, decay: 0.88, pan: 0.34))
        .layered(with: Partial(2, 0.28, attack: 0.006, decay: 0.33))
        .layered(with: Partial(3.013, 0.105, attack: 0.004, decay: 0.13))

    static let ice = Partial(1, 1, attack: 0.004, decay: 0.77)
        .layered(with: Partial(2.018, 0.28, attack: 0.003, decay: 0.24, pan: -0.13))
        .layered(with: Partial(3.49, 0.17, attack: 0.001, decay: 0.115, pan: 0.14))

    static let swell = Partial(1, 1, attack: 0.084, decay: 1.03)
        .layered(with: Partial(2.005, 0.46, attack: 0.132, decay: 0.73))

    static let skin = Partial(1.56, 1, attack: 0.002, decay: 0.088, slide: -7)
        .layered(with: Partial(1, 0.61, attack: 0.001, decay: 0.034, wave: .breath))

    static let reed = Partial(1, 1, attack: 0.155, decay: 0.58, pan: 0.07)
        .layered(with: Partial(1.006, 0.54, attack: 0.082, decay: 0.79, pan: -0.35))
        .layered(with: Partial(2, 0.16, attack: 0.15, decay: 0.35))

    static let dawn = Partial(1, 1, attack: 0.42, decay: 1.67, pan: -0.21)
        .layered(with: Partial(1.998, 0.56, attack: 0.33, decay: 1.33, pan: 0.35))
        .layered(with: Partial(3, 0.22, attack: 0.53, decay: 0.95, pan: 0.20))

    static let lift = Partial(1, 0.72, attack: 0.023, decay: 0.123, slide: 2.9)
        .layered(with: Partial(1, 0.95, attack: 0.034, decay: 0.152, wave: .breath))

    static let settling = Partial(1, 1, attack: 0.003, decay: 0.069, slide: -5)
        .layered(with: Partial(1, 0.89, attack: 0.003, decay: 0.083, wave: .breath))
}
