#if canImport(SwiftUI) && canImport(Metal)
import Foundation
import Observation
import ShakerWorld

/// A replay carries flight inputs, never source code or a saved profile.
/// A guest can use all of Theater and branch without replacing Continue.
@Observable @MainActor final class ReplaySession {
    private(set) var offer: FlightLink?
    private(set) var problem = ""
    var visiting = false
    var presenting: Bool { offer != nil || !problem.isEmpty }
    #if os(WASI)
    private enum Action { case idle, read, copy }
    private struct Result: Decodable { let event: String, value: String }
    @ObservationIgnored private var action: Action = .idle
    private(set) var manualURL = ""
    #else
    var choosing = false
    #endif

    func dismiss() {
        offer = nil
        problem = ""
        discard()
    }

    func discard() {
        #if os(WASI)
        if action != .idle { _ = platformView?.discardReplay() }
        action = .idle
        manualURL = ""
        #else
        choosing = false
        #endif
    }

    private func describe(_ error: Error) -> String {
        (error as? FlightLink.Failure)?.errorDescription ?? "Couldn’t open the replay. Choose a local .orbit file."
    }

    func choose() {
        dismiss()
        #if os(WASI)
        if platformView?.chooseReplay() == true { action = .read }
        else { problem = "Choose a local .orbit file from this browser." }
        #else
        choosing = true
        #endif
    }

    #if os(WASI)
    func receive(_ fragment: String) {
        dismiss()
        do { offer = try FlightLink.read(fragment) }
        catch { problem = describe(error) }
    }

    func copy(_ world: Expedition, film: Theater) {
        discard()
        do {
            let link = try FlightLink.fragment(world.recording, start: film.range.lowerBound)
            guard platformView?.copyReplay(fragment: link) == true else {
                film.message = "Couldn’t create a link. Use Replay file instead."
                return
            }
            action = .copy
            film.message = "Copying replay…"
        } catch { film.message = describe(error) }
    }

    func poll(stage: Stage, film: Theater) {
        switch action {
        case .idle: return
        case .read:
            guard stage == .title else { discard(); return }
        case .copy:
            guard stage == .theater && film.exporting && film.delivery == .none else { discard(); return }
        }
        guard let json = platformView?.replayEvent(), !json.isEmpty else { return }
        let pending = action
        action = .idle
        let result = try? JSONDecoder().decode(Result.self, from: Data(json.utf8))
        if pending == .copy {
            switch result?.event {
            case "copied": film.message = "Replay link copied"
            case "manual":
                manualURL = result?.value ?? ""
                film.message = "Select and copy the link."
            default: film.message = "Couldn’t copy. Use Replay file instead."
            }
            return
        }
        switch result?.event {
        case "cancel": break
        case "tooLarge": problem = describe(FlightLink.Failure.fileSize)
        case "file":
            do {
                guard let data = Data(base64Encoded: result?.value ?? "") else { throw FlightLink.Failure.invalid }
                offer = try FlightLink.file(data)
            } catch { problem = describe(error) }
        default: problem = "Choose a local .orbit file from this browser."
        }
    }
    #elseif os(macOS) || os(iOS)
    func read(_ result: Result<URL, Error>) {
        dismiss()
        do {
            let url = try result.get()
            guard url.isFileURL else { throw FlightLink.Failure.invalid }
            let acquired = url.startAccessingSecurityScopedResource()
            defer { if acquired { url.stopAccessingSecurityScopedResource() } }
            guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                throw FlightLink.Failure.invalid
            }
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            var bytes = Data()
            while let block = try handle.read(upToCount: min(65_536, FlightLink.fileLimit + 1 - bytes.count)),
                  !block.isEmpty {
                bytes.append(block)
                guard bytes.count <= FlightLink.fileLimit else { throw FlightLink.Failure.fileSize }
            }
            offer = try FlightLink.file(bytes)
        } catch { problem = describe(error) }
    }
    #endif
}
#endif
