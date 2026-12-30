import Foundation
#if !os(WASI)
import AVFoundation
#endif

// Short one-shot effects, generated once. No audio files or timeline.
@MainActor final class SoundBank {
    enum Cue: CaseIterable { case crystal, launch, landing, powder, boost }
    static let rate = 16000
    let sounds: [Cue: Data] = Dictionary(
        uniqueKeysWithValues: Cue.allCases.map { cue in
            let length: Float =
                switch cue {
                case .crystal: 0.22
                case .powder: 0.41
                case .boost: 0.49
                default: 0.18
                }
            var pcm = [Int16]()
            var rumble: Float = 0
            for i in 0..<Int(Float(rate) * length) {
                let t = Float(i) / Float(rate)
                let f = t / length
                let noise = rand(i) * 2 - 1
                rumble = rumble * 0.79 + noise * 0.21
                let attack = min(1, t * 650)
                let tail = (1 - f) * (1 - f)
                let wave: Float
                switch cue {
                case .crystal:
                    wave = (sin(t * 7210) * 0.23 + sin(t * 12372) * 0.08) * tail
                case .launch:
                    wave = rumble * sin(f * 3.14159) * 0.8
                case .landing:
                    wave = (sin((695 - t * 1800) * t) * 0.48 + rumble * 0.4) * tail
                case .powder:
                    wave = (noise * 0.19 + rumble * 0.75) * tail
                case .boost:
                    wave = sin(f * 3.14159) * (rumble * 0.75 + 0.11 * sin(t * (318 + 510 * t)))
                }
                pcm.append(Int16(attack * wave * 28000).littleEndian)
            }
            return (cue, pcm.withUnsafeBytes { Data($0) })
        })
    #if !os(WASI)
    private var players: [Cue: AVAudioPlayer] = [:]
    #endif
    #if os(iOS)
    // The session is shared across runs. Leave other apps' audio playing
    // and respect Silent mode even on the first effect.
    private static let canPlayEffects: Bool = {
        do {
            try AVAudioSession.sharedInstance().setCategory(.ambient)
            return true
        } catch {
            print("[Snowshift] Could not configure ambient audio. \(error)")
            return false
        }
    }()
    #endif

    func play(_ cue: Cue) {
        guard let data = sounds[cue] else { return }
        #if os(iOS)
        guard Self.canPlayEffects else { return }
        #endif
        #if os(WASI)
        _ = profiles?.snowSound(samples: data.base64EncodedString(), rate: Double(Self.rate))
        #else
        if players[cue] == nil {
            var wave = Data("RIFF".utf8)
            func append<T: FixedWidthInteger>(_ number: T) {
                withUnsafeBytes(of: number.littleEndian) { wave.append(contentsOf: $0) }
            }
            append(UInt32(36 + data.count))
            wave.append(Data("WAVEfmt ".utf8))
            append(UInt32(16))
            append(UInt16(1))  // PCM
            append(UInt16(1))  // mono
            append(UInt32(Self.rate))
            append(UInt32(Self.rate * 2))
            append(UInt16(2))
            append(UInt16(16))
            wave.append(Data("data".utf8))
            append(UInt32(data.count))
            wave.append(data)
            do {
                players[cue] = try AVAudioPlayer(data: wave)
            } catch {
                print("[Snowshift] Could not load \(cue). \(error)")
                return
            }
        }
        players[cue]?.currentTime = 0
        if players[cue]?.play() != true {
            print("[Snowshift] Could not play \(cue).")
        }
        #endif
    }

    func playChanges(_ previous: Ride, _ current: Ride) {
        if current.gems > previous.gems { play(.crystal) }
        if current.boosting && !previous.boosting { play(.boost) }
        if current.falls > previous.falls {
            play(.powder)
        } else if previous.grounded != current.grounded {
            play(current.grounded ? .landing : .launch)
        }
    }
}
