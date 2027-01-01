import Foundation
import ShakerMedia

extension SoundCheck {
    struct Trial: Encodable {
        let name: String
        let detail: String
        let score: ReconstructionScore
        let match: Double
        let wavBytes: Int
        let sourceBytes: Int
        let pcmBytes: Int
        let numericLiterals: Int
        let sourceFraction: Double
        let literalFraction: Double
        let partials: Int
        let bands: Int
        let points: Int
        let analysisMS: Double
        let renderMS: Double
        let envelopeError: Double
        let bandDifference: Double
        let withinBudget: Bool

        init(input: URL, output: URL, quality: SpectralSound.Detail) throws {
            let data = try SoundCheck.read(input.path)
            let original = try PCMBuffer(wav: data)
            let clock = ContinuousClock()
            let begin = clock.now
            // Only decoded input and the requested quality reach the analyzer.
            let patch = try SpectralSound(analyzing: original, detail: quality)
            analysisMS = Self.milliseconds(begin.duration(to: clock.now))

            let document = MediaDocument.audio(AudioRecipe(source: .synthesized(patch)))
            let source = try document.swiftSource()
            let decoded = try MediaDocument(swiftSource: source)
            guard case .audio(let editable) = decoded,
                  case .synthesized = editable.source, decoded == document, decoded.resourcePaths.isEmpty,
                  editable.effects.isEmpty, !editable.isFrozen else { throw Failure("Expected a self-contained synth.") }
            let playback = clock.now
            let rebuilt = try editable.render()
            renderMS = Self.milliseconds(playback.duration(to: clock.now))
            let wav = rebuilt.wav()
            let comparison = try SpectralComparison(original: original, reproduction: PCMBuffer(wav: wav))
            score = comparison.waveform
            match = score.match
            bandDifference = comparison.bandDifference
            envelopeError = Self.envelopeDifference(original, rebuilt)
            name = input.deletingPathExtension().lastPathComponent
            detail = quality.rawValue
            wavBytes = data.count
            sourceBytes = source.utf8.count
            withinBudget = sourceBytes <= 131_072
            partials = patch.partials.count
            bands = patch.noise.count
            points = patch.partials.reduce(0) { $0 + $1.envelope.count + $1.pitch.count }
                   + patch.noise.reduce(0) { $0 + $1.envelope.count }

            // The standalone literal has no strings with numbers. Count
            // actual numeric tokens, including signs and scientific notation.
            numericLiterals = source.split { $0.isWhitespace || ":,[]()".contains($0) }
                .count { Double($0) != nil }
            let scalarCount = original.samples.count
            pcmBytes = scalarCount * MemoryLayout<Int16>.size
            sourceFraction = Double(sourceBytes) / Double(pcmBytes)
            literalFraction = Double(numericLiterals) / Double(scalarCount)

            // Never overwrite the reference or another run's results.
            let path = output.appendingPathComponent(name)
            try Data(source.utf8).write(to: path.appendingPathExtension("swift"), options: .withoutOverwriting)
            try wav.write(to: path.appendingPathExtension("wav"), options: .withoutOverwriting)
        }

        static func milliseconds(_ duration: Duration) -> Double {
            let parts = duration.components
            return Double(parts.seconds) * 1000 + Double(parts.attoseconds) / 1e15
        }

        // Five millisecond RMS envelopes, normalized by the original's RMS.
        // Independent of the waveform score and the phase of individual tones.
        static func envelopeDifference(_ x: PCMBuffer, _ y: PCMBuffer) -> Double {
            let window = x.sampleRate / 200
            var d = 0.0, e = 0.0
            for channel in 0..<x.channels {
                for start in stride(from: 0, to: x.frameCount, by: window) {
                    var a = 0.0, b = 0.0
                    for i in start..<min(x.frameCount, start + window) {
                        let index = i * x.channels + channel
                        let l = Double(x.samples[index]), r = Double(y.samples[index])
                        a += l * l
                        b += r * r
                    }
                    let delta = sqrt(a) - sqrt(b)
                    d += delta * delta
                    e += a
                }
            }
            return sqrt(d / max(e, 1))
        }
    }

    static func bench(_ source: String, _ destination: String, quality: SpectralSound.Detail) throws {
        let inputs = URL(fileURLWithPath: source, isDirectory: true)
        let directory = URL(fileURLWithPath: destination, isDirectory: true)
        let names = try FileManager.default.contentsOfDirectory(atPath: inputs.path).sorted()
            .filter { $0.lowercased().hasSuffix(".wav") }
        guard !names.isEmpty else { throw Failure("No WAV files found.") }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for name in names {
            do {
                try report(Trial(input: inputs.appendingPathComponent(name), output: directory, quality: quality))
            } catch {
                throw Failure("\(name): \(error)")
            }
        }
    }
}
