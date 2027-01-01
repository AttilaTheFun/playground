import WASILibc

/// Compiled to a real Swift WASI command with the same entry points as
/// the embedded compiler, independently of the interpreter under test.
@main enum Probe {
    static func main() {
        print("Pick: ", terminator: "")
        switch readLine() {
        case "loop":
            print("Spinning")
            while true {}
        case "output":
            let chunk = String(repeating: "x", count: 8192)
            while true { print(chunk) }
        case "again":
            print("Next: ", terminator: "")
            print(readLine()?.utf8.count ?? -1)
            if readLine() == nil { print("EOF") }
        case "files":
            let file = "/tmp/shaker-bundle-0/ProjectLibrary/Message.txt"
            guard fopen(file, "w") == nil, fopen("/etc/hosts", "r") == nil,
                  getenv("PATH") == nil else { exit(1) }
            guard let stream = fopen(file, "r") else { exit(2) }
            defer { fclose(stream) }
            while true {
                let byte = fgetc(stream)
                if byte == EOF { break }
                putchar(byte)
            }
        case .some(let name):
            fputs("stderr\n", stderr)
            print("Hello, " + name)
            exit(7)
        case .none:
            print("EOF")
        }
    }
}
