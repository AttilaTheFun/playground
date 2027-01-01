import Foundation

extension SpectralSound {
    /// Spell the oscillator bank as Swift, with the editable parameters together
    /// and curve points in (seconds, value) order. No PCM data or file paths.
    func literal(parameterized: Bool = false) -> String {
        func curve(_ name: String, _ points: [Point]) -> String {
            guard !points.isEmpty else { return "" }
            var rows = [String]()
            for start in stride(from: 0, to: points.count, by: 4) {
                let group = points[start..<min(start + 4, points.count)]
                rows.append(group.map { "\($0.time): \($0.value)" }.joined(separator: ", "))
            }
            let indent = "\n                        "
            let content = rows.count == 1 ? rows[0] : indent + rows.joined(separator: "," + indent) + ",\n                    "
            return ",\n                    \(name): SpectralSound.curve([\(content)])"
        }
        func list(_ items: [String]) -> String {
            guard !items.isEmpty else { return "[]" }
            return "[\n" + items.map { "                " + $0 + ",\n" }.joined() + "            ]"
        }
        let waves = partials.map { partial in
            ".init(frequency: \(partial.frequency), gain: \(partial.gain), phase: \(partial.phase), channel: \(partial.channel)"
            + curve("envelope", partial.envelope) + curve("pitch", partial.pitch)
            + (partial.wave == .sine ? "" : ", wave: .\(partial.wave.rawValue)") + ")"
        }
        let bands = noise.map { band in
            ".init(low: \(band.low), high: \(band.high), gain: \(band.gain), channel: \(band.channel)"
            + curve("envelope", band.envelope) + ")"
        }
        let pitch = parameterized ? "semitones" : String(semitones)
        let level = parameterized ? "noiseGain" : String(noiseGain)
        let stereo = channels == 2 && (!noise.isEmpty || noiseCorrelation != 0) ? " noiseCorrelation: \(noiseCorrelation)," : ""
        return """
        .synthesized(SpectralSound(
                    sampleRate: \(sampleRate), frames: \(frames), channels: \(channels),
                    semitones: \(pitch), noiseGain: \(level),\(stereo)
                    partials: \(list(waves)),
                    noise: \(list(bands))
                ))
        """
    }
}

extension RecipeReader {
    mutating func spectralSound() throws -> SpectralSound {
        try expect("SpectralSound(")
        let rate: Int = try parameter("sampleRate")
        let frames: Int = try parameter("frames")
        let channels: Int = try parameter("channels")
        let semitones: Double = try parameter("semitones")
        let noiseGain: Double = try parameter("noiseGain")
        let correlation: Double
        if take("noiseCorrelation:") {
            correlation = try number()
            try expect(",")
        } else { correlation = 0 }
        var budget = SpectralSound.pointLimit
        var tones = [SpectralSound.Partial]()
        try expect("partials:")
        try expect("[")
        while !take("]") {
            guard tones.count < SpectralSound.partialLimit else { throw MediaFailure.limit }
            try expect(".init(")
            let hz: Double = try parameter("frequency")
            let gain: Double = try parameter("gain")
            let phase: Double = try parameter("phase")
            try expect("channel:")
            let channel: Int = try number()
            let amplitude = try curve("envelope", budget: &budget)
            let pitch = try curve("pitch", budget: &budget)
            var wave = Waveform.sine
            if take(",") {
                try expect("wave:")
                guard let value = Waveform.allCases.first(where: { take("." + $0.rawValue) })
                else { throw MediaFailure.invalidSource }
                wave = value
            }
            try expect(")")
            tones.append(.init(frequency: hz, gain: gain, phase: phase, channel: channel,
                               envelope: amplitude, pitch: pitch, wave: wave))
            if !take(",") { try expect("]"); break }
        }
        try expect(",")
        try expect("noise:")
        try expect("[")
        var bands = [SpectralSound.NoiseBand]()
        while !take("]") {
            guard bands.count < SpectralSound.bandLimit else { throw MediaFailure.limit }
            try expect(".init(")
            let low: Double = try parameter("low")
            let high: Double = try parameter("high")
            let gain: Double = try parameter("gain")
            try expect("channel:")
            let channel: Int = try number()
            let amplitude = try curve("envelope", budget: &budget)
            try expect(")")
            bands.append(.init(low: low, high: high, gain: gain, channel: channel, envelope: amplitude))
            if !take(",") { try expect("]"); break }
        }
        try expect(")")
        return SpectralSound(sampleRate: rate, frames: frames, channels: channels,
                             semitones: semitones, noiseGain: noiseGain, noiseCorrelation: correlation,
                             partials: tones, noise: bands)
    }

    private mutating func parameter<T: LosslessStringConvertible>(_ name: String) throws -> T {
        try expect(name + ":")
        let value: T = try number()
        try expect(",")
        return value
    }

    private mutating func curve(_ name: String, budget: inout Int) throws -> [SpectralSound.Point] {
        let start = bytes
        guard take(","), take(name + ":") else { bytes = start; return [] }
        let pairs = take("SpectralSound.curve(")
        try expect("[")
        var points = [SpectralSound.Point]()
        while !take("]") {
            guard budget > 0 else { throw MediaFailure.limit }
            budget -= 1
            if !pairs { try expect(".init(") }
            let time: Double = try number()
            if pairs { try expect(":") } else { try expect(",") }
            let level: Double = try number()
            if !pairs { try expect(")") }
            points.append(.init(time, level))
            if !take(",") { try expect("]"); break }
        }
        if pairs {
            guard !points.isEmpty else { throw MediaFailure.invalidSource }
            try expect(")")
        }
        return points
    }
}
