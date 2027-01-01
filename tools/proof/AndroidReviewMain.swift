import Foundation

/// Run only against the explicit emulator serial provisioned for this job.
/// The proof driver installs the APK, supplies a fresh capture directory
/// and crops the system status bar after reading the completed receipt.
@main
private struct AndroidReviewMain {
    struct Shot: Codable {
        let name: String
        let capture: String
    }

    private let adb: String
    private let serial: String
    private let bundle: String
    private let output: URL

    init(_ environment: [String: String]) throws {
        guard let serial = environment["PROOF_ANDROID_SERIAL"], !serial.isEmpty,
              let package = environment["PROOF_ANDROID_PACKAGE"],
              package.wholeMatch(of: /[A-Za-z0-9_]+(\.[A-Za-z0-9_]+)+/) != nil,
              let path = environment["PROOF_ANDROID_CAPTURES"], path.hasPrefix("/") else {
            throw AndroidReviewFailure("Missing the CI emulator, package name or capture directory")
        }
        self.adb = environment["PROOF_ADB"] ?? "adb"
        self.serial = serial
        self.bundle = package
        self.output = URL(fileURLWithPath: path, isDirectory: true)
    }

    func run(_ arguments: [String]) throws -> Data {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        task.arguments = [adb, "-s", serial] + arguments
        task.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        task.standardOutput = pipe
        try task.run()
        let stop = DispatchWorkItem { if task.isRunning { task.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 30, execute: stop)
        defer { stop.cancel() }
        let data = try pipe.fileHandleForReading.readToEnd() ?? Data()
        task.waitUntilExit()
        guard task.terminationStatus == 0 else {
            throw AndroidReviewFailure("adb \(arguments.prefix(2).joined(separator: " ")) failed (\(task.terminationStatus))")
        }
        return data
    }

    func screenshot(_ filename: String) throws {
        let data = try run(["exec-out", "screencap", "-p"])
        guard data.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]) else {
            throw AndroidReviewFailure("The emulator did not return a PNG")
        }
        try data.write(to: output.appendingPathComponent(filename), options: .withoutOverwriting)
    }

    func capture() throws {
        guard try FileManager.default.contentsOfDirectory(atPath: output.path).isEmpty else {
            throw AndroidReviewFailure("Expected an empty capture directory")
        }
        let display = AndroidDisplay(package: bundle) { try run(["shell"] + $0) }
        defer { display.close() }
        var shots: [Shot] = []
        do {
            try display.review { slug, title in
                // The view has appeared. Let the entrance transition finish.
                Thread.sleep(forTimeInterval: 0.6)
                let filename = slug + ".png"
                try screenshot(filename)
                if slug == "editor" {
                    let pixels = try run(["exec-out", "screencap"])
                    guard let rect = AndroidElement.sourceFrame(in: display.current, package: bundle),
                          rect.showsSource(pixels) else {
                        throw AndroidReviewFailure("The Swift source was accessible but not visible in the editor.")
                    }
                }
                shots.append(Shot(name: title, capture: filename))
                print("[android] \(title)")
            }
            try JSONEncoder().encode(shots).write(to: output.appendingPathComponent("shots.json"),
                                                  options: .withoutOverwriting)
        } catch {
            try? display.current.write(to: output.appendingPathComponent("last.xml"), options: .withoutOverwriting)
            try? screenshot("last.png")
            throw error
        }
    }

    static func main() {
        do {
            try AndroidReviewMain(ProcessInfo.processInfo.environment).capture()
        } catch {
            FileHandle.standardError.write(Data("Android review failed. \(error)\n".utf8))
            exit(1)
        }
    }
}
