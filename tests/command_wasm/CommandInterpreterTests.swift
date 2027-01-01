import Foundation
import Testing

@Suite(.serialized, .timeLimit(.minutes(1)))
struct CommandInterpreterTests {
    private let wasm: Data

    init() throws {
        wasm = try Data(contentsOf: URL(fileURLWithPath: "tests/command_wasm/probe.wasm"))
    }

    private struct Result {
        var out = ""
        var err = ""
        var last: CommandInterpreter.Event?
        var prompts = 0
    }

    private func run(_ line: String?, files: [[String: Data]] = []) async -> Result {
        let command = CommandInterpreter(wasm: wasm, title: "Probe", resources: files)
        var result = Result()
        command.start()
        command.start()
        for await event in command.events {
            result.last = event
            switch event {
            case .stdout(let text):
                result.out += text
                if line == "loop", result.out.contains("Spinning") { command.stop() }
            case .stderr(let text): result.err += text
            case .waiting:
                result.prompts += 1
                #expect(result.out == "Pick: ")
                switch line {
                case nil: command.eof()
                case "stop": command.stop()
                case let value?:
                    #expect(!command.send(String(repeating: "x", count: 65_537)))
                    #expect(command.send(value))
                }
            default: break
            }
        }
        #expect(!command.send("too late"))
        return result
    }

    @Test func promptAndStreams() async {
        let result = await run("Māia 🪴")
        #expect(result.prompts == 1)
        #expect(result.out == "Pick: Hello, Māia 🪴\n")
        #expect(result.err == "stderr\n")
        #expect(result.last == .exited(7))
        let eof = await run(nil)
        #expect(eof.out == "Pick: EOF\n")
        #expect(eof.last == .exited(0))
    }

    @Test func promptOncePerLineAcrossSeveralReads() async {
        let command = CommandInterpreter(wasm: wasm, title: "Probe")
        var output = ""
        var waits: [String] = []
        var last: CommandInterpreter.Event?
        command.start()
        for await event in command.events {
            last = event
            switch event {
            case .stdout(let chunk): output += chunk
            case .waiting:
                waits.append(output)
                switch waits.count {
                case 1: #expect(command.send("again"))
                case 2: #expect(command.send(String(repeating: "🪴", count: 8192)))
                default: command.eof()
                }
            default: break
            }
        }
        #expect(waits == ["Pick: ", "Pick: Next: ", "Pick: Next: 32768\n"])
        #expect(output == "Pick: Next: 32768\nEOF\n")
        #expect(last == .exited(0))
    }

    @Test func stopWaitingAndComputing() async {
        let waiting = await run("stop")
        #expect(waiting.last == .stopped)
        let computing = await run("loop")
        #expect(computing.out.contains("Spinning"))
        #expect(computing.last == .stopped)
    }

    @Test func resourcesAreReadOnlyAndPrivateToOneCommand() async {
        let files = [["ProjectLibrary/Message.txt": Data("👋".utf8)]]
        let result = await run("files", files: files)
        #expect(result.out == "Pick: 👋")
        #expect(result.last == .exited(0))
        let missing = await run("files")
        #expect(missing.last == .exited(2))
        let bad = await run("files", files: [["../outside": Data()]])
        #expect(bad.prompts == 0)
        guard case .failed = bad.last else {
            Issue.record("Accepted an invalid resource")
            return
        }
    }

    @Test func boundedOutput() async {
        let result = await run("output")
        #expect(result.out.utf8.count <= 1_048_576)
        #expect(result.last == .failed("Stopped at the terminal output limit."))
    }

    @Test func rejectsUnsupportedImports() async throws {
        var invalid = wasm
        let range = try #require(invalid.range(of: Data("wasi_snapshot_preview1".utf8)))
        invalid[range.lowerBound] = 95
        let command = CommandInterpreter(wasm: invalid, title: "Other")
        command.start()
        var events: [CommandInterpreter.Event] = []
        for await event in command.events { events.append(event) }
        #expect(events == [.failed("This command needs a different runtime.")])
    }
}
