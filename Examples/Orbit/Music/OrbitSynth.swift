import Foundation
import ShakerWorld

/// A sound can be a single oscillator or a composition. Expand the body
/// once per strike. The sample loop then visits only sounding partials.
protocol Instrument: Sendable {
    func strike(_ note: Strike, into synth: inout OrbitSynth)
}

extension Instrument {
    func layered<B: Instrument>(with other: B) -> Layer<Self, B> {
        Layer(body: (self, other))
    }
}

struct Layer<A: Instrument, B: Instrument>: Instrument {
    let body: (A, B)

    func strike(_ note: Strike, into synth: inout OrbitSynth) {
        body.0.strike(note, into: &synth)
        body.1.strike(note, into: &synth)
    }
}

struct Strike {
    let frequency, gain, pan: Float
}

struct Partial: Instrument {
    enum Wave { case sine, breath }
    let wave: Wave
    let ratio, gain, attack, decay, pan, slide: Float

    /// Attack and decay are in seconds, slide in octaves per second.
    init(_ ratio: Float, _ gain: Float, attack: Float, decay: Float,
         pan: Float = 0, slide: Float = 0, wave: Wave = .sine) {
        self.wave = wave
        self.ratio = ratio
        self.gain = gain
        self.attack = attack
        self.decay = decay
        self.pan = pan
        self.slide = slide
    }

    func strike(_ note: Strike, into synth: inout OrbitSynth) {
        synth.start(self, note)
    }
}

/// Phase is in cycles. This short polynomial avoids a transcendental call
/// per oscillator per sample on phones and in the browser.
private func wave(_ phase: Float) -> Float {
    let x = phase * 2 - 1
    let y = 4 * x * (1 - abs(x))
    return y * (0.775 + 0.225 * abs(y))
}

private struct Voice {
    var phase: Float = 0
    var increment, level, edge: Float
    let attack, decay, slide: Float
    let pan: StereoLevel
    let noise: Bool

    init(_ part: Partial, _ note: Strike) {
        let dt = 1 / Float(OrbitScore.sampleRate)
        increment = note.frequency * part.ratio * dt
        level = note.gain * part.gain
        edge = level
        decay = exp(-dt / part.decay)
        attack = decay * exp(-dt / part.attack)
        slide = exp2(part.slide * dt)
        pan = StereoLevel(pan: min(0.98, max(-0.98, note.pan + part.pan)))
        noise = part.wave == .breath
    }

    mutating func sample(rate: Float, air: Float) -> StereoFrame {
        let value = (noise ? air : wave(phase)) * (level - edge)
        level *= decay
        edge *= attack
        phase += increment * rate
        if phase >= 1 { phase -= 1 }
        increment = min(0.375, increment * slide)
        return pan.process(StereoFrame(repeating: value))
    }
}

struct OrbitSynth: Audio {
    var body = GeneratedAudio(state: UInt32(0x91ae2583)) { seed in
        seed = 1664525 &* seed &+ 1013904223
        return StereoFrame(repeating: Float(Int32(bitPattern: seed)) * (1 / 2147483648.0))
    }
    private var voices: [Voice] = []
    private var breeze: Float = 0
    private var gust: Float = 0
    private var pressure: Float = 0
    private var phase: Float = 0
    private var vibrato: Float = 0
    private var device: Float = 0
    private var rate: Float = 1
    private var master: Float = 0
    private var echo = StereoEcho(frames: OrbitScore.sampleRate * 3 / 8, feedback: 0.43, level: 0.21, brightness: 0.37)
    private var submerged = StereoFrame.zero
    var well: Float = 0
    var wind: Float = 0
    var motor: Float = 0
    var frequency: Float = 128
    var slowed: Float = 1
    var volume: Float = 1

    mutating func start(_ part: Partial, _ note: Strike) {
        guard note.gain * part.gain > 0.0001 else { return }
        let voice = Voice(part, note)
        if voices.count < 64 {
            voices.append(voice)
        } else {
            var softest = 0
            for i in 1..<voices.count where voices[i].level < voices[softest].level { softest = i }
            voices[softest] = voice
        }
    }

    mutating func sample() -> StereoFrame {
        let hiss = body.sample().x
        breeze += (hiss - breeze) * 0.22
        gust += (breeze - gust) * 0.18
        pressure += (gust - pressure) * 0.058
        rate += (slowed - rate) * 0.0008
        if volume == 0 {
            master = max(0, master - 1 / Float(OrbitScore.framesPerTick * 3))
        } else {
            master += (volume - master) * 0.002
        }
        var mix = StereoFrame(repeating: (gust - pressure) * wind)
        var i = 0
        while i < voices.count {
            mix += voices[i].sample(rate: rate, air: gust)
            if voices[i].level < 0.00005 {
                voices.swapAt(i, voices.count - 1)
                voices.removeLast()
            } else {
                i += 1
            }
        }
        device += (motor - device) * 0.002
        if device > 0.00001 {
            phase += frequency * rate / Float(OrbitScore.sampleRate)
            if phase >= 1 { phase -= 1 }
            vibrato += 4 / Float(OrbitScore.sampleRate)
            if vibrato >= 1 { vibrato -= 1 }
            let pulse = wave(vibrato)
            let hum = wave(phase) * (0.74 + 0.26 * pulse)
            mix += device * StereoFrame(hum - pressure, hum + pressure)
        }

        let direct = echo.process(mix)
        submerged += (direct - submerged) * 0.068
        let x = (direct + (submerged - direct) * well) * master
        return x / (1 + x * x * 0.36)
    }
}
