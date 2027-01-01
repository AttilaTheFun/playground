/// Shared timeline for aligned versions of one recording. Positions are frame
/// boundaries, from zero through `frameCount`. A selection loops and excludes
/// its upper bound. The host owns playback and supplies elapsed frames.
///
/// Use a fresh value when replacing the recording. A drag can be previewed
/// on a copy and discarded on cancellation without changing the live value.
public struct AuditionTransport: Equatable, Sendable {
    public let sampleRate: Int
    public let frameCount: Int
    public let versionCount: Int
    public private(set) var version: Int
    public private(set) var playhead = 0
    public private(set) var isPlaying = false

    private struct Mark: Equatable, Sendable {
        let anchor: Int
        let end: Int
    }

    private var mark: Mark?

    /// Version indexes start at zero. Missing audio, rate or versions leave
    /// playback disabled, with zero as the placeholder for a missing version.
    public init(sampleRate: Int, frameCount: Int, versionCount: Int = 1, version: Int = 0) {
        self.sampleRate = max(0, sampleRate)
        self.frameCount = max(0, frameCount)
        self.versionCount = max(0, versionCount)
        self.version = max(0, min(version, self.versionCount - 1))
    }

    /// The moving end of a selection, or the current playback position.
    public var caret: Int { mark?.end ?? playhead }

    public var selection: Range<Int>? {
        guard let mark else { return nil }
        return min(mark.anchor, mark.end)..<max(mark.anchor, mark.end)
    }

    public var playbackRange: Range<Int> { selection ?? 0..<frameCount }

    /// Place the caret and clear the loop. Seeking to the end stops playback.
    public mutating func seek(to frame: Int) {
        mark = nil
        playhead = min(frameCount, max(0, frame))
        if playhead == frameCount { isPlaying = false }
    }

    /// Drag in either direction to loop a region from its lower bound.
    /// A click with no extent places the caret instead.
    public mutating func select(from start: Int, to end: Int) {
        let a = min(frameCount, max(0, start))
        let b = min(frameCount, max(0, end))
        guard a != b else { seek(to: a); return }
        mark = Mark(anchor: a, end: b)
        playhead = min(a, b)
    }

    /// Signed arrow step in frames. Without Shift, collapse a selection to
    /// the requested edge. With Shift, keep the opposite endpoint fixed.
    public mutating func move(by frames: Int, extending: Bool = false) {
        guard frames != 0 else { return }
        if extending {
            select(from: mark?.anchor ?? playhead, to: shifted(caret, by: frames, limit: frameCount))
        } else if let selection {
            seek(to: frames < 0 ? selection.lowerBound : selection.upperBound)
        } else {
            seek(to: shifted(playhead, by: frames, limit: frameCount))
        }
    }

    /// Switch aligned audio without disturbing the playhead or loop.
    public mutating func switchVersion(to index: Int) {
        version = max(0, min(index, versionCount - 1))
    }

    public mutating func stepVersion(by steps: Int) {
        version = shifted(version, by: steps, limit: max(0, versionCount - 1))
    }

    private func shifted(_ value: Int, by delta: Int, limit: Int) -> Int {
        value + min(limit - value, max(-value, delta))
    }

    /// Resume in place. After a natural end, play from the beginning.
    public mutating func play() {
        guard sampleRate > 0, frameCount > 0, versionCount > 0 else { return }
        if playhead == frameCount { playhead = 0 }
        isPlaying = true
    }

    public mutating func pause() { isPlaying = false }

    public mutating func togglePlayback() {
        if isPlaying { pause() } else { play() }
    }

    public mutating func stop() {
        pause()
        playhead = playbackRange.lowerBound
    }

    /// Space always retriggers. Shift-Space alternates stop and play.
    /// Both return to the loop start, or zero without a selection.
    public mutating func space(shift: Bool = false) {
        let start = !shift || !isPlaying
        stop()
        if start { play() }
    }

    /// Consume a positive frame delta, even across multiple loop boundaries.
    /// Unselected playback stops exactly at the end of the recording.
    public mutating func advance(frames: Int) {
        guard isPlaying, frames > 0 else { return }
        let range = playbackRange
        let remaining = range.upperBound - playhead
        if frames < remaining {
            playhead += frames
        } else if mark != nil {
            playhead = range.lowerBound + (frames - remaining) % range.count
        } else {
            playhead = frameCount
            pause()
        }
    }
}
