import Foundation
import ShakerGeometry
import ShakerWorld

/// One instance per running game. Follow the newly advanced Flight before
/// rendering each tick. The caller can group ticks into larger audio buffers.
struct OrbitScore: Audio {
    public static let sampleRate = 24_000
    public static let framesPerTick = sampleRate / 120
    private static let pulse = sampleRate / 4

    var body = OrbitSynth()
    private var frames: Int64 = 0
    private var localFrame: Double = 0
    private var nextPulse = 0
    private var scale: Double = 1
    private var bells: [Timed<Strike, Int64>] = []
    private var ground: PlanetID? = .meadow
    private var lit: Set<PlanetID> = [.meadow]
    private var home = false
    private var ready = false
    private var struck = false
    private var motion: Float = 0
    private var bearing: Float = 0
    private var beacon: Float = 0
    private var secretPan: Float = 0
    private var proximity: Float = 0
    private var discoveries = 0
    private var onPulse = false
    private var trials = 0
    private var playing = true

    init() {}

    /// A seek or restart clears pending triggers, ringing notes and echoes.
    /// Resume on the same musical grid without replaying a missed landing.
    mutating func reset(to flight: Flight) {
        self = Self()
        let elapsed = Double(flight.localTime) * Double(Self.sampleRate)
        localFrame = elapsed.truncatingRemainder(dividingBy: Double(Self.pulse * LostChord.length))
        nextPulse = Int((localFrame / Double(Self.pulse)).rounded(.up))
        ground = flight.ground
        lit = flight.lit
        home = flight.won
        ready = flight.chimeReady
        struck = flight.emberBell
        discoveries = flight.secrets.count
        onPulse = flight.trialReady
        trials = flight.countermelody?.cleared.count ?? 0
        follow(flight)
        if nextPulse * Self.pulse > Int(localFrame) {
            // Prime the current bar. In its last subdivision, nextPulse
            // already belongs to the following bar, even at the loop seam.
            let bar = (nextPulse - 1) / LostChord.pulsesPerBar
            if let first = LostChord.phrases[bar].first { sound(first.value) }
        }
    }

    mutating func follow(_ flight: Flight) {
        guard playing else { return }
        let offset = flight.objectiveTarget - flight.position
        bearing = dot(offset.normalized(), flight.right)
        // Dawn completes the main route, but Listen can still lead the
        // traveler to the last overtone and back to Meadow’s bell.
        beacon = flight.won && flight.objective != .overtone ? 0 : 0.029 / (1 + 0.054 * offset.length)
        proximity = flight.secretProximity
        if proximity > 0, let id = flight.ground, let note = flight.secretLocation(id) {
            let fromVisor = note - flight.position - flight.normal * 0.9
            secretPan = dot(fromVisor.normalized(), flight.right)
        }
        if let track = flight.countermelody {
            let cue = flight.trialReady
            if cue && !onPulse {
                let towards = (flight.trialTarget - flight.position).normalized()
                bell(88, after: 0, gain: 0.036, pan: dot(towards, flight.right))
            }
            if track.cleared.count > trials {
                bell(74, after: 0, gain: 0.05, pan: -0.24)
                bell(81, after: 1480, gain: 0.05, pan: 0.28)
                bell(86, after: 4020, gain: 0.033, pan: 0)
            }
            onPulse = cue
            trials = track.cleared.count
        } else {
            onPulse = false
            trials = 0
        }
        if flight.secrets.count > discoveries {
            bell(86, after: 0, gain: 0.060, pan: secretPan)
            bell(90, after: 1_920, gain: 0.049, pan: secretPan * 0.45)
            bell(93, after: 3_840, gain: 0.036, pan: 0)
            if flight.allSecrets { bell(98, after: 6_720, gain: 0.035, pan: 0) }
        }
        discoveries = flight.secrets.count
        scale = Double(flight.timeScale)
        motion = min(1, flight.speed / 10)
        // The slingshot darkens and bends the timbre without shifting the
        // beat. Only the time bubble stretches the whole score.
        body.well = flight.eclipseIntensity
        body.slowed = (0.90 + flight.timeScale * 0.10) * (1 - 0.22 * body.well)
        body.wind = motion * (flight.ground == nil ? 0.029 : 0.006)
        body.motor = flight.toolTarget == nil ? 0 : 0.058
        switch flight.tool {
        case .attract:
            body.frequency = 146.83 * (flight.objective == .pearl ? 1 + flight.pearlCharge : 1)
        case .repel: body.frequency = 220
        case .anchor: body.frequency = 98
        case .tether: body.frequency = 164.81
        }

        if ground != nil && flight.ground == nil {
            LostChord.lift.strike(Strike(frequency: 198, gain: 0.119, pan: 0), into: &body)
        }
        if ground == nil && flight.ground != nil {
            LostChord.settling.strike(Strike(frequency: 120, gain: 0.186, pan: 0), into: &body)
        }
        if !ready && flight.chimeReady {
            bell(88, after: 0, gain: 0.071, pan: bearing)
            bell(93, after: 1_440, gain: 0.058, pan: -bearing)
        }
        if !struck && flight.emberBell {
            LostChord.swell.strike(Strike(frequency: 146.83, gain: 0.167, pan: 0), into: &body)
            bell(62, after: 0, gain: 0.108, pan: 0)
        }
        if !home && flight.won {
            // Let the last beacon open out into the complete voicing.
            for (i, key) in [50, 57, 62, 66, 76, 81].enumerated() {
                bell(key, after: i * 3_600, gain: 0.12 - Float(i) * 0.011, pan: Float(i - 2) * 0.16)
            }
        } else if flight.lit.count > lit.count {
            let key: Int
            switch flight.ground {
            case .frost: key = 74
            case .tide: key = 78
            case .ember: key = 76
            case .chime: key = 81
            default: key = 69
            }
            bell(key, after: 0, gain: 0.113, pan: -0.23)
            bell(key + 7, after: 3_000, gain: 0.076, pan: 0.27)
        }
        ground = flight.ground
        lit = flight.lit
        home = flight.won
        ready = flight.chimeReady
        struck = flight.emberBell
    }

    /// Stop admitting attacks, then let the last few milliseconds reach
    /// silence. reset(to:) also reopens the gates for a new game.
    mutating func fadeOut() {
        playing = false
        bells.removeAll()
        body.volume = 0
    }

    /// Appends interleaved signed 16-bit stereo. Buffer size does not
    /// affect event order or oscillator state.
    mutating func render(frames count: Int, into pcm: inout [Int16]) {
        renderPCM16(frames: count, into: &pcm)
    }

    /// Four 120 Hz simulation ticks accompany one 30 fps movie frame.
    /// Match live playback by observing the state after each input.
    mutating func movieFrame(_ music: Expedition, through end: Int, sound: Bool, into pcm: inout [Int16]) {
        pcm.removeAll(keepingCapacity: true)
        let short = Int(frames) / Self.framesPerTick + end - music.tick <= 5
        for _ in 0..<4 {
            guard sound, music.tick < end else {
                pcm.append(contentsOf: repeatElement(Int16(0), count: Self.framesPerTick * 2))
                continue
            }
            music.seek(to: music.tick + 1)
            follow(music.state)
            if !short && end - music.tick < 5 { fadeOut() }
            render(frames: Self.framesPerTick, into: &pcm)
            // The normal release would suppress the very first attack of a
            // short clip. Taper its final tick with equal gain in both ears.
            if short && music.tick == end {
                for i in 0..<(Self.framesPerTick * 2) {
                    let index = pcm.count - 1 - i
                    pcm[index] = Int16(Int(pcm[index]) * (i / 2) / Self.framesPerTick)
                }
            }
        }
    }

    mutating func sample() -> StereoFrame {
        if localFrame >= Double(nextPulse * Self.pulse) {
            if nextPulse == LostChord.length {
                localFrame -= Double(nextPulse * Self.pulse)
                nextPulse = 0
            }
            if playing { playPulse() }
            nextPulse += 1
        }
        while let bell = bells.last, bell.time == frames {
            LostChord.ice.strike(bell.value, into: &body)
            bells.removeLast()
        }
        localFrame += scale
        frames += 1
        return body.sample()
    }

    private mutating func bell(_ key: Int, after delay: Int, gain: Float, pan: Float) {
        let note = Strike(frequency: LostChord.frequency(key), gain: gain, pan: pan)
        bells.append(Timed(note, at: frames + Int64(delay)))
        bells.sort { $0.time > $1.time }
    }

    private mutating func playPulse() {
        let pulse = nextPulse % LostChord.length
        let bar = pulse / LostChord.pulsesPerBar
        let beat = pulse % LostChord.pulsesPerBar
        let phrase = LostChord.phrases[bar]
        for event in phrase where event.time == beat { sound(event.value) }
        // An occasional high reflection gives the next objective a bearing.
        if beacon > 0, bar.isMultiple(of: 2), beat == 4, let anchor = phrase.first {
            bell(anchor.value.key + 24, after: 0, gain: beacon, pan: bearing)
        }
        // Hidden overtones shimmer in pairs. Closing the distance doubles
        // their frequency of occurrence, independently of the stereo cue.
        if proximity > 0.015, beat.isMultiple(of: proximity > 0.54 ? 3 : 6), let anchor = phrase.first {
            bell(anchor.value.key + 31, after: 0, gain: 0.031 * proximity, pan: secretPan)
            bell(anchor.value.key + 36, after: 1_680, gain: 0.019 * proximity, pan: secretPan)
        }
    }

    private mutating func sound(_ note: LostChord.Note) {
        let gain = note.gain * (1 + 0.15 * motion)
        let strike = Strike(frequency: LostChord.frequency(note.key), gain: gain, pan: note.pan)
        switch note.part {
        case .meadow: LostChord.seed.strike(strike, into: &body)
        case .frost where lit.contains(.frost): LostChord.ice.strike(strike, into: &body)
        case .tide where lit.contains(.tide): LostChord.swell.strike(strike, into: &body)
        case .ember where lit.contains(.ember): LostChord.skin.strike(strike, into: &body)
        case .chime where lit.contains(.chime): LostChord.reed.strike(strike, into: &body)
        case .home where home: LostChord.dawn.strike(strike, into: &body)
        default: break
        }
    }
}
