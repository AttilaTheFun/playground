import Foundation
import SwiftUI

/// The browser service owns a disposable command worker. Its opaque ID belongs
/// to this presentation and is never reused on another run.
struct BrowserTerminal: View {
    let id: String
    let title: String
    let close: () -> Void

    private struct Event: Decodable {
        var text: String?
        var stream: Int?
        var waiting: Bool?
        var exitCode: Int?
        var failure: String?
    }

    @State private var input = ""
    @State private var transcript = ""
    @State private var status = "Starting…"
    @State private var started = false
    @State private var waiting = false
    @State private var finished = false
    @State private var lastStream = 1
    @FocusState private var focused: Bool
    private var interactive: Bool { BrowserProjectHost.service?.interactiveCommands() == true }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(title, systemImage: "terminal").font(.headline).lineLimit(1)
                Spacer()
                Button(finished || !started ? "Done" : "Stop", action: leave)
                    .accessibilityIdentifier("terminal-close")
            }
            Text(status).font(.subheadline).foregroundColor(.secondary)
            Divider()
            if !started && !interactive && !finished {
                Text("This browser can’t pause a running Swift program for input. Enter any lines it should read before starting. The program receives end of file after these lines.")
                TextEditor(text: $input)
                    .font(.system(size: 14, design: .monospaced))
                    .accessibilityLabel("Initial input")
                    .frame(minHeight: 100)
                Button("Start Command") { start() }
                    .disabled(input.utf8.count > 65_536)
            } else {
                output
                if interactive && !finished {
                    Divider()
                    HStack {
                        TextField("Standard input", text: $input)
                            .textFieldStyle(.roundedBorder)
                            .focused($focused)
                            .onSubmit { send(eof: false) }
                        Button("Send") { send(eof: false) }
                            .disabled(input.utf8.count > 65_536)
                        Button("EOF") { send(eof: true) }
                            .help("End standard input")
                    }
                    .disabled(!waiting)
                }
            }
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear {
            if interactive { start() }
            else { status = "Input before launch" }
        }
        .onDisappear { stop() }
    }

    private var output: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: transcript)
                        .font(.system(size: 14, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("terminal-output")
                    Color.clear.frame(height: 1).id("terminal-end")
                }
            }
            .onChange(of: transcript) { _ in reader.scrollTo("terminal-end", anchor: .bottom) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func start() {
        guard !started, !finished, let service = BrowserProjectHost.service else { return }
        started = true
        guard service.startCommand(id: id, title: title, input: input) else {
            finish("Couldn’t start this command. Rebuild and try again.")
            return
        }
        input = ""
        status = "Running"
        Task { @MainActor in
            do {
                while !finished {
                    let json = try await service.nextCommandEvent(id: id)
                    guard !finished else { return }
                    var buffer = transcript
                    var streamID = lastStream
                    var message: String?
                    for event in try JSONDecoder().decode([Event].self, from: Data(json.utf8)) {
                        if let code = event.exitCode { message = "Exited with code \(code)"; break }
                        if let failure = event.failure { message = failure; break }
                        if let text = event.text, let stream = event.stream {
                            if stream == 2 && streamID != 2 {
                                if !buffer.isEmpty && !buffer.hasSuffix("\n") { buffer += "\n" }
                                buffer += "stderr › "
                            }
                            buffer += text
                            streamID = stream
                        }
                        if event.waiting == true {
                            status = "Waiting for input"
                            waiting = true
                            focused = true
                        }
                    }
                    // Publish once per batch, even for a program that writes byte by byte.
                    lastStream = streamID
                    transcript = buffer.utf8.count > 65_536
                        ? String(decoding: buffer.utf8.suffix(49_152), as: UTF8.self) : buffer
                    if let message { finish(message); return }
                }
            } catch {
                if !finished { finish("Lost the connection to this command.") }
            }
        }
    }

    private func send(eof: Bool) {
        guard waiting, !finished, eof || input.utf8.count <= 65_536 else { return }
        guard BrowserProjectHost.service?.commandInput(id: id, line: eof ? "" : input, eof: eof) == true else {
            finish("Couldn’t send standard input.")
            return
        }
        if !eof {
            transcript += input + "\n"
            lastStream = 1
        }
        input = ""
        waiting = false
        status = "Running"
    }

    private func finish(_ message: String) {
        status = message
        stop()
    }

    private func stop() {
        finished = true
        BrowserProjectHost.service?.stopCommand(id: id)
    }

    private func leave() {
        stop()
        close()
    }
}
