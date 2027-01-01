import Foundation
import ShakerMedia
import Testing

struct InstrumentMixerTests {
    private func sine(_ hertz: Double, rate: Int = 44_100, strongerThird: Bool = false) throws -> PCMBuffer {
        var data = [Int16]()
        for i in 0..<(rate / 3) {
            let phase = 2 * Double.pi * hertz * Double(i) / Double(rate)
            let fundamental = 4_000 * sin(phase)
            let sample = Int16(fundamental + (strongerThird ? 11_000 * sin(3 * phase) : 0))
            // Stereo summation loses every note in this recording.
            data.append(sample)
            data.append(-sample)
        }
        return try PCMBuffer(sampleRate: rate, channels: 2, samples: data)
    }

    @Test func pitchedRecordingCanHaveALouderHarmonic() throws {
        for rate in [8_000, 22_050, 44_100, 48_000, 96_000] {
            let buffer = try sine(269.81, rate: rate, strongerThird: true)
            let estimated = try #require(SampleInstrument.estimatePitch(in: buffer))
            #expect(abs(estimated - 269.81) < 0.15)
        }
    }

    @Test func rootEstimateAcceptsOneFrameBeyondThirtyMilliseconds() throws {
        for rate in [8_000, 22_050, 44_100, 48_000, 96_000] {
            let signal = try sine(440, rate: rate)
            let frames = rate * 3 / 100
            func clip(_ length: Int) throws -> PCMBuffer {
                let samples = Array(signal.samples.prefix(length * signal.channels))
                return try PCMBuffer(sampleRate: rate, channels: signal.channels, samples: samples)
            }
            #expect(SampleInstrument.estimatePitch(in: try clip(frames - 1)) == nil)
            let pitch = try #require(SampleInstrument.estimatePitch(in: clip(frames + 1)))
            #expect(abs(pitch - 440) < 1)
        }
    }

    @Test func silentOrUnpitchedAudioStillPlaysWithAManualRoot() throws {
        for frames in [1, 8_000] {
            let buffer = try PCMBuffer(sampleRate: 8_000, channels: 1, samples: .init(repeating: 300, count: frames))
            #expect(SampleInstrument.estimatePitch(in: buffer) == nil)
            let instrument = try SampleInstrument(buffer: buffer, rootFrequency: 440, sustain: true)
            #expect(instrument.loop == nil)
            #expect(throws: MediaFailure.invalidAudio) {
                try SampleInstrument(buffer: buffer, rootFrequency: .nan)
            }
        }
    }

    @Test func middleCRemainsInTuneAcrossRatesAndLoopEdges() throws {
        let note = try SampleInstrument(buffer: sine(295, rate: 22_050), rootFrequency: 295, sustain: true)
        try #require(note.loop != nil)
        var mixer = try InstrumentMixer(instruments: [note], sampleRate: 48_000)
        #expect(mixer.strike(60, voice: 60) == true)
        let rendered = try mixer.render(frames: 48_000)
        let hz = try #require(SampleInstrument.estimatePitch(in: rendered))
        #expect(abs(hz - 261.6256) < 0.15)
        #expect(mixer.time == 1)
        let output = rendered.samples
        #expect(output.suffix(512).contains { abs(Int($0)) > 1_000 })
        #expect(stride(from: 0, to: output.count, by: 2).allSatisfy { output[$0] == -output[$0 + 1] })
        mixer.release(voice: 60)
        let end = try mixer.render(frames: 5_000)
        #expect(end.samples.prefix(128).contains { $0 != 0 })
        #expect(end.samples.suffix(128).allSatisfy { $0 == 0 })
        #expect(!mixer.isPlaying)
    }

    @Test func zeroDurationTapSurvivesOneCallbackThenStops() throws {
        let note = try SampleInstrument(buffer: sine(440), rootFrequency: 440)
        var mixer = try InstrumentMixer(instruments: [note])
        mixer.strike(69, voice: 69)
        mixer.release(voice: 69)
        let first = try mixer.render(frames: 1_024)
        #expect(first.samples.suffix(200).contains { abs(Int($0)) > 1_000 })
        _ = try mixer.render(frames: 44_100)
        #expect(!mixer.isPlaying)
    }

    @Test func unquantizedTakeSupportsOfflineChunksAndDistinctNotes() throws {
        let sound = try SampleInstrument(buffer: sine(440, rate: 8_000), rootFrequency: 440, sustain: true)
        var mixer = try InstrumentMixer(instruments: [sound], sampleRate: 8_000)
        let notes: [InstrumentPerformance.Note] = [
            .init(pitch: 69, start: 0.061625, duration: 0.1),
            .init(pitch: 76, start: 0.11225, duration: 0.33),
        ]
        try mixer.play(notes)
        var offline = mixer
        let all = try offline.render(frames: 4_800)
        #expect(all.samples.prefix(493 * 2).allSatisfy { $0 == 0 })
        #expect(all.samples[494 * 2] != 0)
        var chunks = [Int16]()
        for frames in [493, 128, 1_283, 2_896] {
            chunks += try mixer.render(frames: frames).samples
        }
        #expect(all.samples == chunks)
        #expect(all.samples[3_000...6_000].contains { $0 != 0 })
        #expect(all.samples.suffix(128).allSatisfy { $0 == 0 })

        var single = try InstrumentMixer(instruments: [sound], sampleRate: 8_000)
        try single.play([notes[0]])
        let isolated = try single.render(frames: 4_800)
        #expect(isolated.samples.prefix(898 * 2) == all.samples.prefix(898 * 2))
        #expect(isolated.samples[900 * 2] != all.samples[900 * 2])
    }

    @Test func repeatedChangesReplaceFutureVoicesAndBoundTheirRelease() throws {
        let note = try SampleInstrument(buffer: sine(440), rootFrequency: 440, sustain: true)
        var mixer = try InstrumentMixer(instruments: [note])
        for _ in 0..<3 {
            for n in 0..<InstrumentPerformance.noteLimit {
                #expect(mixer.strike(69, voice: 1_000 + n, at: mixer.time + Double(n) * 0.002) == true)
            }
            _ = try mixer.render(frames: 512)
            mixer.silence()
        }
        let decay = try mixer.render(frames: 4_410)
        #expect(decay.samples.suffix(1_000).allSatisfy { $0 == 0 })
        #expect(!mixer.isPlaying)
        #expect(try mixer.render(frames: 50_000).samples.allSatisfy { $0 == 0 })
    }

    @Test func refusedPerformanceKeepsTheCurrentSound() throws {
        let sample = try SampleInstrument(buffer: sine(440), rootFrequency: 440)
        var mixer = try InstrumentMixer(instruments: [sample])
        mixer.strike(69, voice: 69)
        #expect(mixer.strike(69, voice: 69, elapsed: .infinity) == false)
        #expect(mixer.strike(69, instrument: 3, voice: 69) == false)
        #expect(mixer.strike(69, voice: 69, hold: .nan) == false)
        #expect(mixer.strike(-2, voice: 69) == false)
        #expect(throws: MediaFailure.invalidAudio) {
            try mixer.play([.init(pitch: 69, start: 0, duration: -1)])
        }
        #expect(try mixer.render(frames: 512).samples.contains { $0 != 0 })
    }
}
