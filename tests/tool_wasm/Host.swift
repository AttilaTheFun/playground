import Foundation
import ShakerEditorDescription
import ShakerMedia
import ShakerToolRunner
import ShakerWorkspace

/// Verify the standalone PhotoTools package. Optionally write the same
/// messages and expected replies for guest_editor_worker_test.cjs.
@main struct ToolProof {
    private enum Failure: Error { case usage, declaration, schema, settings, pixels }
    private struct Exchange: Encodable {
        let input: Data
        let expected: Data
    }

    static func main() async {
        do { try await prove() } catch {
            FileHandle.standardError.write(Data("Tool proof failed. \(error)\n".utf8))
            exit(1)
        }
    }

    private static func prove() async throws {
        let arguments = CommandLine.arguments
        guard (3...4).contains(arguments.count) else { throw Failure.usage }
        let root = URL(fileURLWithPath: arguments[2])
        guard let package = try SwiftPackageFolder(opening: root, includingResources: true),
              let entry = try ToolCatalog(package: package).matching(input: "RGBImage")
                .first(where: { $0.id == "PhotoTools.Tint" }) else { throw Failure.declaration }
        let module = try ToolModule(entry: entry, selected: URL(fileURLWithPath: arguments[1]))
        let runner = ToolRunner()
        let fields = try await runner.inspect(module: module, entry: entry)
        let amount = try ToolSetting(name: "amount", kind: .number, defaultValue: "0.75", minimum: 0, maximum: 1)
        guard fields == [amount] else { throw Failure.schema }
        let input = try RGBImage(width: 2, height: 1, pixels: [255, 0, 0, 0, 0, 255]).bmp()
        for settings in [["amount": "1.01"], ["unknown": "0"]] {
            let request = try ToolRequest(entry: entry, input: input, settings: settings)
            do {
                _ = try await runner.process(module: module, request: request)
                throw Failure.settings
            } catch is ToolSetting.Failure {}
        }
        let discovery = try ToolMessage(action: .inspect, id: entry.id, type: entry.registration.input)
        var proof = [try Exchange(input: discovery.encoded(), expected: discovery.reply(fields: fields).encoded())]
        let steps: [([String: String], [UInt8])] = [
            (["amount": "1"], [54, 54, 54, 18, 18, 18]),
            (["amount": "0"], [255, 0, 0, 0, 0, 255]),
            ([:], [104, 41, 41, 14, 14, 78])
        ]
        for (settings, pixels) in steps {
            let request = try ToolRequest(entry: entry, input: input, settings: settings)
            let result = try await runner.process(module: module, request: request)
            guard try RGBImage(bmp: result).pixels == pixels else { throw Failure.pixels }
            let value = try ToolMessage(action: .process, id: entry.id, type: entry.registration.input,
                                        values: request.settings, payload: request.input)
            proof.append(try Exchange(input: value.encoded(), expected: value.reply(payload: result).encoded()))
        }
        // The largest RGBImage must also fit the native execution budget.
        var pixels = [UInt8](repeating: 0, count: 1_024 * 768 * 3)
        for p in stride(from: 0, to: pixels.count, by: 3) { pixels[p] = 255 }
        let full = try RGBImage(width: 1_024, height: 768, pixels: pixels)
        let large = try ToolRequest(entry: entry, input: full.bmp(), settings: ["amount": "1"])
        let output = try await runner.process(module: module, request: large)
        let gray = try RGBImage(bmp: output)
        guard gray.width == full.width, gray.height == full.height,
              gray.pixels.allSatisfy({ $0 == 54 }) else { throw Failure.pixels }
        if arguments.count == 4 {
            try JSONEncoder().encode(proof).write(to: URL(fileURLWithPath: arguments[3]), options: .withoutOverwriting)
        }
        print("PhotoTools.Tint passed schema, setting validation and four RGB comparisons up to 1,024 × 768.")
    }
}
