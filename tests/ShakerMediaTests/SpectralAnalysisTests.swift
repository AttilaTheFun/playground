import Foundation
import ShakerMedia
import Testing

// Diagnostic signals are generated independently from the oscillator and FFT.
// Compare the render too. A peak listing alone cannot detect a phase slip.
private func probe(rate: Int, frames: Int, _ sample: (Double) -> Double) throws -> PCMBuffer {
    let values = (0..<frames).map { i in
        Int16(clamping: Int((32_768 * sample(Double(i) / Double(rate))).rounded()))
    }
    return try PCMBuffer(sampleRate: rate, channels: 1, samples: values)
}

private func errorRatio(_ input: PCMBuffer, _ output: PCMBuffer) -> Double {
    var error = 0.0, power = 0.0
    for (a, b) in zip(input.samples, output.samples) {
        let delta = Double(a) - Double(b)
        error += delta * delta
        power += Double(a) * Double(a)
    }
    return sqrt(error / power)
}

@Test(arguments: [8_000, 16_000, 44_100, 48_000, 96_000])
func aSteadyOffBinSignalKeepsItsPhaseAndLastPartialWindow(rate: Int) throws {
    let input = try probe(rate: rate, frames: rate / 2 + 243) { t in
        0.6 * sin(2 * .pi * 436.29 * t + 1.25)
    }
    let sound = try SpectralSound(analyzing: PCMBuffer(wav: input.wav()))
    let first = try #require(sound.partials.first)
    #expect(sound.partials.count == 1)
    #expect(sound.noise.isEmpty)
    #expect(abs(first.frequency - 436.29) < 0.01)
    #expect(abs(first.phase - 1.25) < 0.01)
    #expect(abs(first.gain - 0.6) < 0.005)
    #expect(first.pitch.isEmpty)
    let output = try sound.render()
    #expect(input.frameCount == output.frameCount)
    #expect(output.sampleRate == rate)
    #expect(errorRatio(input, output) < 0.01)
}

@Test func oneComponentCrossingZeroDoesNotTurnTheOtherIntoAnAttack() throws {
    let input = try probe(rate: 16_000, frames: 16_000) { t in
        0.2 * sin(2 * .pi * 115.9 * t) + 0.12 * cos(2 * .pi * 1_230 * t)
    }
    let sound = try SpectralSound(analyzing: input)
    let low = try #require(sound.partials.first { abs($0.frequency - 115.9) < 0.05 })
    #expect((0.18...0.35).contains(low.gain))
    #expect(try errorRatio(input, sound.render()) < 0.1)
}

@Test func aLinearSweepCanBeEditedAsTwoPitchPoints() throws {
    let input = try probe(rate: 44_100, frames: 44_100) { t in
        0.5 * sin(2 * .pi * (257 + 196 * t) * t + 0.8)
    }
    let sound = try SpectralSound(analyzing: input)
    #expect(sound.partials.count == 1)
    #expect(sound.noise.isEmpty)
    let tone = try #require(sound.partials.first)
    #expect(tone.pitch.count == 2)
    let a = try #require(tone.pitch.first)
    let b = try #require(tone.pitch.last)
    #expect(abs(a.value * tone.frequency - 257) < 0.05)
    #expect(abs(b.value * tone.frequency - 649) < 0.05)
    #expect(try errorRatio(input, sound.render()) < 0.01)
}

@Test func aWidePitchSlideEndingNearZeroStillMakesAValidCurve() throws {
    let rate = 48_000
    let samples = (0..<(2 * rate)).reversed().map { i -> Int16 in
        let t = Double(i) / Double(rate)
        return Int16(19_000 * sin(2 * .pi * (1.25 + 600 * t) * t + 0.23))
    }
    let input = try PCMBuffer(sampleRate: rate, channels: 1, samples: samples)
    let sound = try SpectralSound(analyzing: input)
    let output = try sound.render()
    #expect(!sound.partials.isEmpty)
    #expect(errorRatio(input, output) < 0.15)
}

@Test func independentlyDecayingPartialsSurviveAsEditableEnvelopes() throws {
    let input = try probe(rate: 16_000, frames: 16_000) { t in
        let slow = 0.47 * exp(-2 * t) * sin(2 * .pi * 397.6 * t)
        let fast = 0.35 * exp(-8 * t) * sin(2 * .pi * 1_275.9 * t + 0.4)
        return slow + fast
    }
    var sound = try SpectralSound(analyzing: input, detail: .detailed)
    let a = try #require(sound.partials.firstIndex { abs($0.frequency - 397.6) < 0.1 })
    let b = try #require(sound.partials.firstIndex { abs($0.frequency - 1_275.9) < 0.1 })
    #expect(sound.partials[a].envelope.count > 2)
    #expect(sound.partials[b].envelope.count > 2)
    let original = try sound.render()
    #expect(errorRatio(input, original) < 0.1)
    sound.partials[b].gain = 0
    #expect(try sound.render() != original)
}

@Test func oppositePolarityStereoCannotCancelDuringAnalysis() throws {
    let mono = try probe(rate: 16_000, frames: 6_004) { t in 0.38 * sin(2 * .pi * 581.87 * t) }
    let input = try PCMBuffer(sampleRate: 16_000, channels: 2, samples: mono.samples.flatMap { [$0, -$0] })
    let sound = try SpectralSound(analyzing: input, detail: .compact)
    #expect(sound.channels == 2)
    #expect(sound.partials.map(\.channel) == [0, 1])
    #expect(try errorRatio(input, sound.render()) < 0.01)
}

@Test(arguments: [1.0, -1.0, 0.5, 0.0])
func noiseKeepsTheStereoRelationship(correlation: Double) throws {
    // A mono ambience in a stereo file must not turn into two unrelated
    // noise generators. Include a partly shared signal and an inverted pair.
    var state = UInt32(28)
    func sample() -> Double {
        state = state &* 1_664_525 &+ 1_013_904_223
        return Double(state) / 2_147_483_648 - 1
    }
    var samples = [Int16]()
    for _ in 0..<12_000 {
        let left = sample()
        let right = correlation * left + sqrt(1 - correlation * correlation) * sample()
        samples.append(Int16(12_000 * left))
        samples.append(Int16(12_000 * right))
    }
    let input = try PCMBuffer(sampleRate: 16_000, channels: 2, samples: samples)
    let sound = try SpectralSound(analyzing: input)
    let rendered = try sound.render()
    var ll = 0.0, rr = 0.0, lr = 0.0
    for i in 0..<rendered.frameCount {
        let l = Double(rendered.samples[i * 2]), r = Double(rendered.samples[i * 2 + 1])
        ll += l * l
        rr += r * r
        lr += l * r
    }
    #expect(abs(lr / sqrt(ll * rr) - correlation) < 0.07)
    let recipe = MediaDocument.audio(AudioRecipe(source: .synthesized(sound)))
    #expect(try MediaDocument(swiftSource: recipe.swiftSource()) == recipe)
}

@Test func aShortNoiseBurstDoesNotFillItsSilentLeadInOrTail() throws {
    var state: UInt32 = 53
    var values = [Int16](repeating: 0, count: 12_000)
    for i in 2_000..<3_200 {
        state = state &* 1_103_515_245 &+ 12_345
        let random = Double(state) / 2_147_483_648 - 1
        values[i] = Int16(29_000 * random * exp(-Double(i - 2_000) / 300))
    }
    let input = try PCMBuffer(sampleRate: 16_000, channels: 1, samples: values)
    let sound = try SpectralSound(analyzing: input)
    #expect(!sound.noise.isEmpty)
    let output = try sound.render()
    #expect(output.samples.prefix(1_999).allSatisfy { $0 == 0 })
    #expect(output.samples.suffix(from: 3_201).allSatisfy { $0 == 0 })
    #expect(!output.samples.contains { $0 == .min || $0 == .max })
    func power(_ buffer: PCMBuffer) -> Double {
        buffer.samples.reduce(0.0) { $0 + Double($1) * Double($1) }
    }
    #expect((0.9...1.1).contains(power(output) / power(input)))
    #expect(sound == (try SpectralSound(analyzing: input)))
}

@Test(arguments: [0, 1_769, 4_003])
func aClickRetainsItsTimeAndLevelAtTheEndsAndInsideTheSample(frame: Int) throws {
    var values = [Int16](repeating: 0, count: 4_004)
    values[frame] = 19_000
    let input = try PCMBuffer(sampleRate: 48_000, channels: 1, samples: values)
    for detail in SpectralSound.Detail.allCases {
        let sound = try SpectralSound(analyzing: input, detail: detail)
        #expect(sound.partials.isEmpty && sound.noise.count == 1)
        let output = try sound.render()
        #expect(abs(abs(Int(output.samples[frame])) - 19_000) < 2)
        #expect(output.samples.filter { $0 != 0 }.count == 1)
        let review = try SpectralComparison(original: input, reproduction: output)
        #expect(review.bandDifference < 0.001)
    }
}

@Test func aResourceBecomesStandaloneSourceWithoutBakingInEffects() throws {
    let input = try probe(rate: 48_000, frames: 37_001) { t in 0.4 * sin(2 * .pi * 345.8 * t) }
    let wav = input.wav()
    #expect(wav.count > 65_536)
    let original = AudioRecipe(source: .resource("Resources/pulse.wav"), effects: [
        .gain(0.34), .reverse, .trim(start: 0.1, end: 0.6),
    ])
    #expect(throws: MediaFailure.missingResource) { try original.resynthesized() }
    let linked = try original.resolving { _ in wav }
    let result = try linked.resynthesized()
    #expect(result.effects == original.effects)
    #expect(result.resourcePaths.isEmpty)
    #expect(try linked.render().frameCount == result.render().frameCount)
    #expect(try errorRatio(linked.render(), result.render()) < 0.01)
    let source = try MediaDocument.audio(result).swiftSource()
    #expect(source.utf8.count < 1_500)
    #expect(!source.contains("pulse.wav"))
    #expect(!source.contains("base64"))
    #expect(try MediaDocument(swiftSource: source) == .audio(result))
    #expect(try linked.replacing(effects: []).render().wav() == wav)
    #expect(throws: MediaFailure.frozen) { try linked.freeze().resynthesized() }
}

@Test func shortOrSilentInputsAndCancellationDoNotProduceAReplacement() async throws {
    let empty = try PCMBuffer(sampleRate: 16_000, channels: 1, samples: Array(repeating: 0, count: 256))
    let tiny = try PCMBuffer(sampleRate: 16_000, channels: 1, samples: [0, 1, -1])
    #expect(throws: MediaFailure.silentAudio) { try SpectralSound(analyzing: empty) }
    #expect(throws: MediaFailure.shortAudio) { try SpectralSound(analyzing: tiny) }
    let cancelled = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        return try SpectralSound(analyzing: empty)
    }
    await #expect(throws: CancellationError.self) { try await cancelled.value }
}

@Test func comparisonSeparatesWaveformErrorFromDifferencesInEnergy() throws {
    let a = try probe(rate: 16_000, frames: 4_000) { t in 0.3 * sin(2 * .pi * 370 * t) }
    let b = try PCMBuffer(sampleRate: 16_000, channels: 1, samples: a.samples.map(-))
    let c = try probe(rate: 16_000, frames: 4_000) { t in 0.3 * sin(2 * .pi * 1_530 * t) }
    let exact = try SpectralComparison(original: a, reproduction: a)
    #expect(exact.relativeError == 0 && exact.bandDifference == 0)
    #expect(exact.bandMatch == .close)
    let opposite = try SpectralComparison(original: a, reproduction: b)
    #expect(opposite.relativeError == 2 && opposite.bandDifference == 0)
    #expect(opposite.bandMatch == .close)
    let different = try SpectralComparison(original: a, reproduction: c)
    #expect(different.bandDifference > 0.95)
    #expect(different.bandMatch == .loose)
    let short = try PCMBuffer(sampleRate: 16_000, channels: 1, samples: [0])
    #expect(throws: MediaFailure.invalidAudio) { try SpectralComparison(original: short, reproduction: a) }
    #expect(throws: MediaFailure.silentAudio) { try SpectralComparison(original: short, reproduction: short) }
}

@Test func changingVowelFormantsProduceBoundedEditableSource() throws {
    // A synthetic glottal pulse train with two moving resonances. No voice
    // recording is needed to exercise the voiced and unvoiced transitions.
    var seed = UInt32(928)
    let rate = 16_000
    let input = try probe(rate: rate, frames: rate) { t in
        let pulse = (t * 124).truncatingRemainder(dividingBy: 1) / 124
        let blend = min(1, max(0, (t - 0.28) * 4))
        let low = sin(2 * Double.pi * (650 - blend * 340) * pulse)
        let high = sin(2 * Double.pi * (1_250 + blend * 950) * pulse)
        seed = seed &* 1_664_525 &+ 1_013_904_223
        let hiss = Double(seed) / 2_147_483_648 - 1
        let voiced = (0.55 * low + 0.27 * high) * exp(-340 * pulse)
        return t < 0.08 || t > 0.9 ? 0.18 * hiss : voiced
    }
    for detail in SpectralSound.Detail.allCases {
        let sound = try SpectralSound(analyzing: input, detail: detail)
        #expect((1...detail.voices).contains(sound.partials.count))
        #expect(!sound.noise.isEmpty)
        let audio = try sound.render()
        let measurement = try SpectralComparison(original: input, reproduction: audio)
        #expect(measurement.relativeError.isFinite)
        #expect(measurement.bandDifference < 0.55)
        let document = MediaDocument.audio(AudioRecipe(source: .synthesized(sound)))
        let text = try document.swiftSource()
        #expect(text.utf8.count <= 260_000)
        #expect(try MediaDocument(swiftSource: text) == document)
    }
}
