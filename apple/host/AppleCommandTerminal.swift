import SwiftUI

/// A terminal for one embedded command. The surrounding Run window owns
/// the interpreter and the Inspector. Dismissing it always unblocks stdin.
struct AppleCommandTerminal: View {
    let command: CommandInterpreter
    @State private var transcript = AttributedString()
    @State private var revision = 0
    @State private var input = ""
    @State private var status = "Running"
    @State private var waiting = false
    @State private var finished = false
    @FocusState private var editing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(status, systemImage: "terminal")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("command-status")
                Spacer()
                if !finished {
                    Button("Stop") { command.stop() }
                        .accessibilityIdentifier("command-stop")
                }
            }
            Divider()
            ScrollViewReader { reader in
                ScrollView {
                    Text(transcript)
                        .font(.body.monospaced())
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("command-output")
                    Color.clear.frame(height: 1).id("end")
                }
                .onChange(of: revision) { _, _ in reader.scrollTo("end", anchor: .bottom) }
            }
            if !finished {
                Divider()
                HStack {
                    TextField("Standard input", text: $input)
                        .font(.body.monospaced())
                        .textFieldStyle(.roundedBorder)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                        .focused($editing)
                        .onSubmit(send)
                        .accessibilityIdentifier("command-input")
                    Button("Send", action: send)
                        .disabled(input.utf8.count > 65_536)
                        .accessibilityIdentifier("command-send")
                    Button("EOF") {
                        command.eof()
                        resume()
                    }
                    .accessibilityLabel("End input")
                    .accessibilityIdentifier("command-eof")
                }
                .disabled(!waiting)
                if input.utf8.count > 65_536 {
                    Text("Use at most 64 KiB per line.").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding()
        .task {
            command.start()
            for await event in command.events {
                if Task.isCancelled { break }
                switch event {
                case .stdout(let text): append(text)
                case .stderr(let text): append(text, color: .red)
                case .waiting:
                    waiting = true
                    status = "Waiting for input"
                    editing = true
                case .exited(let code): finish("Exited with status \(code)")
                case .stopped: finish("Stopped")
                case .failed(let message):
                    append("\n" + message, color: .red)
                    finish("Command failed")
                }
            }
        }
    }

    private func append(_ text: String, color: Color? = nil) {
        var next = AttributedString(text)
        if let color { next.foregroundColor = color }
        transcript.append(next)
        revision += 1
    }

    private func send() {
        guard waiting, command.send(input) else { return }
        append(input + "\n", color: .accentColor)
        input = ""
        resume()
    }

    private func resume() {
        waiting = false
        editing = false
        status = "Running"
    }

    private func finish(_ message: String) {
        editing = false
        waiting = false
        finished = true
        status = message
    }
}
