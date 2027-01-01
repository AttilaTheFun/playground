import Foundation
import Testing

/// Read the public CLI output, including the score computed from the WAVs
/// after the generated Swift recipe has been parsed and rendered.
struct Score: Decodable {
    let exact: Bool
    let differentSamples: Int
    let score: Double
}

private struct Trial: Decodable {
    let name: String
    let detail: String
    let score: Score
    let sourceBytes: Int
    let pcmBytes: Int
    let numericLiterals: Int
    let sourceFraction: Double
    let literalFraction: Double
    let withinBudget: Bool
}

func withScratch(_ body: (URL) throws -> Void) throws {
    let root = try #require(ProcessInfo.processInfo.environment["TEST_TMPDIR"])
    let scratch = URL(fileURLWithPath: root).appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: scratch) }
    try body(scratch)
}

@discardableResult
func run(_ arguments: [String], executable: String = "tools/sound_check/sound_check", status: Int32 = 0) throws -> Data {
    let process = Process()
    let pipe = Pipe()
    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = arguments
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = pipe
    if status != 0 { process.standardError = pipe }
    try process.run()
    let data = try pipe.fileHandleForReading.readToEnd() ?? Data()
    process.waitUntilExit()
    if process.terminationStatus != status { FileHandle.standardError.write(data) }
    try #require(process.terminationReason == .exit)
    try #require(process.terminationStatus == status, "\(executable) \(arguments)")
    return data
}

func benchmark(_ inputs: URL, detail: String, names: Set<String>, exact: Bool) throws {
    let group = inputs.lastPathComponent
    let output = inputs.deletingLastPathComponent().appendingPathComponent(group + "-" + detail)
    let data = try run(["bench", detail, inputs.path, output.path])
    let trials = try data.split(separator: 10).map { try JSONDecoder().decode(Trial.self, from: $0) }
    try #require(trials.count == names.count && Set(trials.map(\.name)) == names)
    for trial in trials {
        let label = "\(group)/\(trial.name) \(detail)"
        let source = try Data(contentsOf: output.appendingPathComponent(trial.name + ".swift"))
        #expect(trial.detail == detail, "\(label)")
        #expect(trial.withinBudget && trial.sourceBytes == source.count && (1...131_072).contains(source.count), "\(label)")
        #expect(trial.pcmBytes > 0 && trial.numericLiterals > 0, "\(label)")
        #expect(trial.sourceFraction == Double(source.count) / Double(trial.pcmBytes), "\(label)")
        #expect(trial.literalFraction == Double(trial.numericLiterals) / Double(trial.pcmBytes / 2), "\(label)")
        if detail == "compact" {
            #expect(10 * source.count <= trial.pcmBytes, "\(label)")
        }
        if exact {
            #expect(trial.score.exact && trial.score.differentSamples == 0, "\(label)")
        } else {
            #expect(trial.score.score >= 0.90, "\(label)")
        }
        print("\(label) score=\(trial.score.score) differences=\(trial.score.differentSamples)"
            + " Swift=\(source.count)/\(trial.pcmBytes) literals=\(trial.numericLiterals)/\(trial.pcmBytes / 2)")
    }
}
