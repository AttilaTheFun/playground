import Foundation
import ShakerMedia

@main
enum SoundCheck {
    struct Failure: Error, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }

    static func main() {
        do {
            try run(Array(CommandLine.arguments.dropFirst()))
        } catch {
            FileHandle.standardError.write(Data("sound_check: \(error)\n".utf8))
            exit(2)
        }
    }

    static func read(_ path: String) throws -> Data {
        let url = URL(fileURLWithPath: path)
        let attributes = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard attributes.isRegularFile == true, let bytes = attributes.fileSize,
              bytes <= MediaDocument.resourceByteLimit else { throw Failure("Expected a supported WAV at \(path)") }
        return try Data(contentsOf: url)
    }

    static func report(_ measurement: some Encodable) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var data = try encoder.encode(measurement)
        data.append(10)
        FileHandle.standardOutput.write(data)
    }

    static func run(_ arguments: [String]) throws {
        if arguments.count == 4, arguments[0] == "bench",
           let quality = SpectralSound.Detail(rawValue: arguments[1]) {
            try bench(arguments[2], arguments[3], quality: quality)
            return
        }
        if arguments.first == "signals", arguments.count == 2 {
            let root = URL(fileURLWithPath: arguments[1], isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try Signals.make { name, value in
                let output = root.appendingPathComponent(name + ".wav")
                try value.wav().write(to: output, options: .withoutOverwriting)
            }
            return
        }
        if arguments.count == 2 {
            let a = try PCMBuffer(wav: read(arguments[0]))
            let b = try PCMBuffer(wav: read(arguments[1]))
            guard a.frameCount == b.frameCount, a.channels == b.channels, a.sampleRate == b.sampleRate
            else { throw Failure("Both WAVs must have the same frame count, channel count and sample rate.") }
            try report(ReconstructionScore(original: a, reproduction: b))
            return
        }
        throw Failure("Usage: sound_check original.wav reproduction.wav")
    }
}
