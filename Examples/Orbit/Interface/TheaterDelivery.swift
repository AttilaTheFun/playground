#if canImport(SwiftUI) && canImport(Metal)
import Foundation
import ShakerWorld
#if os(macOS)
import AppKit
#endif

extension Theater {
    var range: ClosedRange<Int> {
        let first = playhead == duration ? 0 : playhead
        let end = min(duration, first + 60 * Flight.tickRate)
        return first...end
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
        do { try save(FlightArchive(world.recording).data(), named: "Flight.orbit") }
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
        startTick = clip.lowerBound
        playing = false
        #if os(WASI)
        guard platformView?.captureVideo(sound: sound) == true else {
            message = "Video unavailable here. Save the input replay instead."
            return
        }
        scrub(world, to: startTick)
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
    func captureEnded(ok: Bool) {
        guard delivery == .saving || delivery == .recording else { return }
        delivery = ok ? .ready : .none
        playing = false
        message = ok ? "Your movie is ready" : "Recording was interrupted"
    }

    func finishMovie() {
        guard delivery == .recording else { return }
        playing = false
        delivery = .saving
        if platformView?.finishVideo(keep: true) != true { captureEnded(ok: false) }
    }

    func saveMovie() {
        if platformView?.saveVideo(name: "Orbit") == true { message = "Movie download started" }
        else { message = "Download unavailable" }
    }
    #elseif os(iOS) || os(macOS)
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
