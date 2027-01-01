import Foundation

/// A successful build is pending until ProjectBuilds rechecks every input
/// and the terminal appears. A stale callback cannot send input, consume
/// events, or stop a newer run.
@MainActor
final class AndroidCommand {
    static let shared = AndroidCommand()

    private struct Pending {
        var wasm: Data
        var resources: [[String: Data]]
    }

    private var id: String?
    private var pending: Pending?
    private var active: CommandInterpreter?

    func prepare(id: String, wasm: Data, resources: [[String: Data]]) {
        active?.stop()
        active = nil
        self.id = id
        pending = Pending(wasm: wasm, resources: resources)
    }

    func start(id: String, title: String) -> Bool {
        guard self.id == id, let pending else { return false }
        self.pending = nil
        let command = CommandInterpreter(wasm: pending.wasm, title: title, resources: pending.resources)
        active = command
        command.start()
        return true
    }

    func input(id: String, line: String, eof: Bool) -> Bool {
        guard self.id == id, let active else { return false }
        if eof { active.eof(); return true }
        return active.send(line)
    }

    func stop(id: String) {
        guard self.id == id else { return }
        self.id = nil
        pending = nil
        active?.stop()
        active = nil
    }

    func next(id: String) async throws -> String {
        struct Event: Encodable {
            var text: String?
            var stream: Int?
            var waiting: Bool?
            var exitCode: Int32?
            var failure: String?
        }
        guard self.id == id, let active else { throw CancellationError() }
        for await value in active.events {
            guard self.id == id, self.active === active else { throw CancellationError() }
            let event: Event
            switch value {
            case .stdout(let text): event = Event(text: text, stream: 1)
            case .stderr(let text): event = Event(text: text, stream: 2)
            case .waiting: event = Event(waiting: true)
            case .exited(let code): event = Event(exitCode: code)
            case .failed(let message): event = Event(failure: message)
            case .stopped: event = Event(failure: "Stopped")
            }
            return String(decoding: try JSONEncoder().encode([event]), as: UTF8.self)
        }
        throw CancellationError()
    }
}
