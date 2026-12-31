#if canImport(SwiftUI) && canImport(Metal)
import Foundation
import ShakerWorld
#if os(macOS)
import AppKit
#endif

extension Theater {
    private var range: ClosedRange<Int> {
        TheaterClock.clip(playhead: playhead, duration: duration)
    }

    var rangeLabel: String {
        let first = Double(range.lowerBound) / 120
        let end = Double(range.upperBound) / 120
        return String(format: "Movie from %.1fs to %.1fs", first, end)
    }

    func cancelExport() {
        #if os(WASI)
        if delivery == .recording || delivery == .saving || delivery == .ready {
            _ = platformView?.finishVideo(keep: false)
        }
        restoreMovieSelection()
        #elseif os(macOS) || os(iOS)
        writeTask?.cancel()
        writeTask = nil
        item = nil
        #endif
        delivery = .none
        search = nil
        testFile = nil
        exporting = false
        message = ""
    }

    func findMiss(_ world: Expedition) {
        guard delivery == .none else { return }
        do {
            search = try LandingTest.Search(world.recording)
            playing = false
            message = "Checking the first missed landing…"
            delivery = .checking
        } catch { message = "This take can’t be saved as a test." }
    }

    func checkNextApproach() {
        guard let search else { return }
        do {
            guard let test = try search.advance() else { return }
            self.search = nil
            testFile = test.fixture
            message = String(format: "Missed jump at %.1fs · Replay verified", Double(test.launch) / Double(Flight.tickRate))
            delivery = .testReady
        } catch {
            self.search = nil
            delivery = .none
            message = (error as? LandingTest.Failure) == .noMiss
                ? "No missed landings in this take." : "Couldn’t verify the landing."
        }
    }

    func saveTest() {
        guard delivery == .testReady, let testFile else { return }
        save(testFile, named: "Landing.orbit")
    }

    func saveTake(_ world: Expedition) {
        do { try save(FlightArchive(world.recording).data(preferring: FlightLink.fileLimit), named: "Flight.orbit") }
        catch { message = "Couldn’t encode the replay." }
    }

    private func save(_ bytes: Data, named name: String) {
        #if os(WASI)
        let text = String(decoding: bytes, as: UTF8.self)
        let started = platformView?.saveSession(text: text, name: name) == true
        let notice = delivery == .testReady ? "Test download started" : "Replay download started"
        message = started ? notice : "Download unavailable"
        #elseif os(macOS) || os(iOS)
        do {
            guard let url = try destination(name) else { return }
            try bytes.write(to: url, options: .withoutOverwriting)
            completed(url)
        } catch { message = "Couldn't save the replay" }
        #endif
    }

    func beginExport(_ world: Expedition, sound: Bool) {
        guard duration > 0 && delivery == .none else { return }
        let clip = range
        playing = false
        #if os(WASI)
        guard platformView?.captureVideo(sound: sound) == true else {
            message = "Video unavailable here. Save the input replay instead."
            return
        }
        // Web capture borrows the visible world. The chosen frame may
        // be the very end of the take, even when the movie starts earlier.
        movieSelection = (world, playhead, speed)
        scrub(world, to: clip.lowerBound)
        movie = MovieCapture(clip)
        speed = 1
        delivery = .recording
        message = "Recording the viewport"
        playing = true
        #elseif os(macOS) || os(iOS)
        do {
            guard let url = try destination("Orbit.mp4") else { return }
            let take = world.recording
            let rig = self.rig
            delivery = .saving
            message = "Rendering…"
            writeTask = Task { [weak self] in
                do {
                    try await FilmRenderer.export(take, clip: clip, rig: rig, sound: sound, to: url) { fraction in
                        self?.message = "Rendering  " + String(Int(fraction * 100)) + "%"
                    }
                    guard !Task.isCancelled else { return }
                    self?.completed(url)
                } catch {
                    guard !Task.isCancelled else { return }
                    self?.message = error.localizedDescription
                    self?.delivery = .none
                }
                self?.writeTask = nil
            }
        } catch { message = "Couldn't open the movie file" }
        #endif
    }

    #if os(WASI)
    private func restoreMovieSelection() {
        guard let saved = movieSelection else { return }
        movieSelection = nil
        speed = saved.speed
        scrub(saved.world, to: saved.tick)
    }

    /// A failed draw cannot reach the end of the clip or submit another frame.
    func cancelCapture() {
        guard delivery == .recording || delivery == .saving else { return }
        playing = false
        cancelExport()
    }

    func captureEnded(ok: Bool) {
        guard delivery == .saving || delivery == .recording else { return }
        restoreMovieSelection()
        delivery = ok ? .ready : .none
        playing = false
        message = ok ? "Your movie is ready" : "Recording was interrupted"
    }

    func finishMovie(at tick: Int) {
        guard delivery == .recording else { return }
        movie.finish(at: tick)
    }

    // The audio queue can be full when playback freezes. On the first
    // successful retry, queue the fade before drawing the final frame.
    func prepareFinalMovieFrame(sound: AudioOutput) -> Bool {
        guard delivery == .recording, !playing else { return false }
        if sound.flushFade() { return true }
        if movie.fadeTimedOut(at: ProcessInfo.processInfo.systemUptime) {
            _ = platformView?.finishVideo(keep: false)
            captureEnded(ok: false)
        }
        return false
    }

    func submittedFinalMovieFrame() {
        guard delivery == .recording, !playing else { return }
        delivery = .saving
        message = "Finishing movie…"
        if platformView?.finishVideo(keep: true) != true { captureEnded(ok: false) }
    }

    func saveMovie() {
        if platformView?.saveVideo(name: "Orbit") == true { message = "Movie download started" }
        else { message = "Download unavailable" }
    }
    #elseif os(iOS) || os(macOS)
    func prepareReplayLink(_ world: Expedition) {
        guard exporting, delivery == .none else { return }
        do {
            item = try FlightLink.shareURL(world.recording, playhead: playhead)
            let start = FlightLink.firstTick(playhead: playhead, duration: world.recording.duration)
            message = String(format: "Full replay · Starts at %.1fs\nNo Swift code or profile",
                             Double(start) / Double(Flight.tickRate))
            delivery = .ready
        } catch {
            message = (error as? FlightLink.Failure)?.errorDescription ?? "Couldn’t create a link. Use Replay file instead."
        }
    }

    private func destination(_ name: String) throws -> URL? {
        #if os(macOS)
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        panel.canCreateDirectories = true
        panel.message = "Choose a new filename to keep older takes."
        return panel.runModal() == .OK ? panel.url : nil
        #else
        let files = FileManager.default
        let dir = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent(name)
        #endif
    }

    private func completed(_ url: URL) {
        item = url
        delivery = .ready
        #if os(macOS)
        message = "Saved " + url.lastPathComponent
        #else
        message = "Ready to share"
        #endif
    }
    #endif
}
#endif
