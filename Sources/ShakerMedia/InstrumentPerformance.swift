import Foundation

/// Keyboard and pointer input for a pitched instrument. Pass times in seconds
/// from the same monotonic clock. A returned pitch starts or stops one voice.
public struct InstrumentPerformance: Sendable {
    /// A take stores pitches and times independently of the selected instrument.
    /// C4 is 60. Times are in seconds, with the first attack at zero.
    public struct Note: Codable, Equatable, Sendable {
        public let pitch: Int
        public let start: Double
        public fileprivate(set) var duration: Double

        public init(pitch: Int, start: Double, duration: Double) {
            self.pitch = pitch
            self.start = start
            self.duration = duration
        }
    }

    public enum ExportFailure: LocalizedError {
        case recording, empty

        public var errorDescription: String? {
            switch self {
            case .recording: "Finish recording before exporting your take."
            case .empty: "Record at least one note before exporting a take."
            }
        }
    }

    /// A completed take remains playable and exportable at either limit.
    public enum RecordingLimit: Equatable, Sendable { case duration, noteCount }

    public static let octaves = 0...8
    public static let pitches = 12...125
    public static let limit = 60.0
    public static let noteLimit = 512

    public private(set) var octave = 4
    public private(set) var isRecording = false
    public private(set) var reachedLimit: RecordingLimit?
    /// In attack order. Notes still being recorded have zero duration until
    /// their last input releases them or the take finishes.
    public private(set) var take = [Note]()
    public var held: Set<Int> { Set(inputs.values) }
    /// Entries still growing in the current take. A released tap may have
    /// zero duration if its press and release shared a host clock tick.
    public var openNotes: Set<Int> { Set(recording.values) }

    private enum Input: Hashable, Sendable {
        case key(Int), pointer(Int)
    }

    private var inputs = [Input: Int]()
    private var recording = [Int: Int]() // pitch to index in take
    private var origin: Double?
    private var position = 0.0

    public init() {}

    /// Physical key codes or their single US keyboard labels, starting at C.
    private static let keys = [
        "KeyA", "KeyW", "KeyS", "KeyE", "KeyD", "KeyF", "KeyT", "KeyG", "KeyY",
        "KeyH", "KeyU", "KeyJ", "KeyK", "KeyO", "KeyL", "KeyP", "Semicolon", "Quote",
    ]
    private static func offset(_ code: String) -> Int? {
        let name: String = switch code {
        case ";": "Semicolon"
        case "'": "Quote"
        default: code.utf8.count == 1 ? "Key" + code.uppercased() : code
        }
        return keys.firstIndex(of: name)
    }

    public static func pitch(for code: String, octave: Int) -> Int? {
        guard octaves.contains(octave), let offset = offset(code) else { return nil }
        return (octave + 1) * 12 + offset
    }

    /// Held keys keep their pitch until release.
    public mutating func setOctave(_ octave: Int) {
        self.octave = max(Self.octaves.lowerBound, min(octave, Self.octaves.upperBound))
    }

    @discardableResult
    public mutating func press(_ code: String, at time: Double) -> Int? {
        let digit = code.hasPrefix("Digit") ? code.dropFirst(5) : code[...]
        if digit.utf8.count == 1, let octave = Int(digit), Self.octaves.contains(octave) {
            setOctave(octave)
            return nil
        }
        guard let key = Self.offset(code) else { return nil }
        return press(.key(key), pitch: (octave + 1) * 12 + key, at: time)
    }

    @discardableResult
    public mutating func release(_ code: String, at time: Double) -> Int? {
        guard let key = Self.offset(code) else { return nil }
        return release(.key(key), at: time)
    }

    /// For a slide to another key, release this pointer before pressing again.
    @discardableResult
    public mutating func press(pointer id: Int, pitch: Int, at time: Double) -> Int? {
        press(.pointer(id), pitch: pitch, at: time)
    }

    @discardableResult
    public mutating func release(pointer id: Int, at time: Double) -> Int? {
        release(.pointer(id), at: time)
    }

    private mutating func press(_ input: Input, pitch: Int, at time: Double) -> Int? {
        // Bound simultaneous inputs even if a host loses pointer-up events.
        guard time.isFinite, Self.pitches.contains(pitch), inputs[input] == nil, inputs.count < 64 else { return nil }
        let sounding = inputs.values.contains(pitch)
        inputs[input] = pitch
        guard !sounding else { return nil }
        if isRecording {
            if origin == nil {
                origin = time
                take.removeAll(keepingCapacity: true)
            }
            position = elapsed(at: time)
            if position >= Self.limit || take.count == Self.noteLimit {
                finish(at: time)
            } else {
                recording[pitch] = take.count
                take.append(Note(pitch: pitch, start: position, duration: 0))
            }
        }
        return pitch
    }

    private mutating func release(_ input: Input, at time: Double) -> Int? {
        guard let pitch = inputs.removeValue(forKey: input), !inputs.values.contains(pitch) else { return nil }
        if let index = recording.removeValue(forKey: pitch) {
            position = elapsed(at: time)
            take[index].duration = position - take[index].start
            if position >= Self.limit || (take.count == Self.noteLimit && recording.isEmpty) {
                finish(at: time)
            }
        }
        return pitch
    }

    /// Arm without replacing the previous take until a new note sounds.
    public mutating func record() {
        reachedLimit = nil
        isRecording = true
    }

    /// Time since the first attack, in seconds.
    public func elapsed(at time: Double) -> Double {
        guard let origin, time.isFinite else { return position }
        return min(Self.limit, max(position, time - origin))
    }

    /// Call from the transport clock, including during rests. Reaching a
    /// minute closes every open note even without another key event.
    @discardableResult
    public mutating func advanceRecording(to time: Double) -> Double {
        guard isRecording, origin != nil else { return 0 }
        let now = elapsed(at: time)
        position = now
        if now >= Self.limit { finish(at: time) }
        return now
    }

    /// End all recorded notes without interrupting live playing.
    public mutating func finish(at time: Double) {
        let end = elapsed(at: time)
        if origin != nil {
            if end >= Self.limit { reachedLimit = .duration }
            else if take.count == Self.noteLimit { reachedLimit = .noteCount }
        }
        for index in recording.values {
            take[index].duration = end - take[index].start
        }
        disarm()
    }

    private mutating func disarm() {
        recording.removeAll()
        origin = nil
        position = 0
        isRecording = false
    }

    public mutating func clearTake() {
        reachedLimit = nil
        disarm()
        take.removeAll()
    }

    /// Export a completed take. Round both endpoints to microseconds so a
    /// release and a simultaneous attack stay aligned after editing as Swift.
    public func swiftSource() throws -> String {
        guard !isRecording else { throw ExportFailure.recording }
        guard !take.isEmpty else { throw ExportFailure.empty }
        func seconds(_ micros: Int) -> String {
            var digits = String(1_000_000 + micros % 1_000_000).dropFirst()
            while digits.count > 1 && digits.last == "0" { digits.removeLast() }
            return "\(micros / 1_000_000).\(digits)"
        }
        var source = "import ShakerMedia\n\nlet take: [InstrumentPerformance.Note] = [\n"
        for note in take {
            let start = Int((note.start * 1_000_000).rounded())
            let end = Int(((note.start + note.duration) * 1_000_000).rounded())
            source += "    .init(pitch: \(note.pitch), start: \(seconds(start)), duration: \(seconds(end - start))),\n"
        }
        return source + "]\n"
    }

    /// On focus loss, also stop playback in the audio host.
    public mutating func panic(at time: Double) {
        finish(at: time)
        inputs.removeAll()
    }
}
