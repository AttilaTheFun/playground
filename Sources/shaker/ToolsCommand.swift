import ArgumentParser
import Foundation
import ShakerMCP

struct ToolsCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "tool", abstract: "Discover and process assets using Shaker tools.",
        subcommands: [List.self, Run.self, Pack.self])

    struct Pack: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Export a saved Swift package with one explicitly approved image or audio tool.",
            discussion: """
            This runs the selected module's isolated inspector without granting media.
            It checks the registration in Editor.swift, includes the normal source ZIP
            and its assets, and adds this one module. Existing files are never replaced.
            Open the result with Project Options > Open Swift ZIP in the browser.
            """)
        @Argument(help: "The registered product and type, such as PhotoTools.Tint.") var id: String
        @Option(help: "The client project containing Package.swift and Editor.swift.") var package: String
        @Option(help: "Approved local WebAssembly tool.") var moduleFile: String
        @Option(name: .shortAndLong, help: "New Swift ZIP file.") var output: String

        func run() async throws {
            let destination = URL(fileURLWithPath: output)
            guard destination.pathExtension.lowercased() == "zip" else {
                throw ValidationError("Choose a new .zip file.")
            }
            guard !FileManager.default.fileExists(atPath: destination.path) else {
                throw ValidationError("That file already exists. Choose a new .zip file.")
            }
            let bytes = try await ToolArchive.pack(id: id, package: URL(fileURLWithPath: package),
                                                  module: URL(fileURLWithPath: moduleFile))
            try Task.checkCancellation()
            try bytes.write(to: destination, options: .withoutOverwriting)
            print(destination.path)
        }
    }

    struct List: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Show registered transformations and their output formats without running any provider.")
        @Option(help: "Package containing Editor.swift. Omit for the standard tools.") var package: String?

        func run() async throws {
            let choices = try AssetTools.list(in: package.map { URL(fileURLWithPath: $0) })
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            print(String(decoding: try encoder.encode(choices), as: UTF8.self))
        }
    }

    struct Run: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Apply one named tool to a WAV, BMP or UTF-8 text file.",
            discussion: """
            Running a provider explicitly approves its module for this input. The output extension selects
            the format. For reconstruction, level=0 is compact, 1 balanced and 2 detailed.
            Example: shaker tool run Shaker.LiveTrace logo.bmp --set colors=4 -o Logo.swift
            """)
        @Argument(help: "The registered product and type, such as Shaker.ReconstructSound.") var id: String
        @Argument(help: "Path to the selected asset.") var input: String
        @Option(help: "Package containing Editor.swift.") var package: String?
        @Option(help: "Wasm module for the named provider. Defaults to its registered resource.") var moduleFile: String?
        @Option(name: .customLong("set"), help: "Field=value. Repeat for different fields.") var settings: [String] = []
        @Option(name: .shortAndLong, help: "New output file. Existing files are preserved.") var output: String

        func run() async throws {
            var fields = [String: String]()
            for setting in settings {
                guard let equals = setting.firstIndex(of: "="), equals != setting.startIndex else {
                    throw ValidationError("Use --set field=value.")
                }
                let name = String(setting[..<equals])
                guard fields[name] == nil else { throw ValidationError("Specify each field once.") }
                fields[name] = String(setting[setting.index(after: equals)...])
            }
            let destination = URL(fileURLWithPath: output)
            let asset = try AssetTools(selected: URL(fileURLWithPath: input),
                                       package: package.map { URL(fileURLWithPath: $0) }, allowing: id,
                                       module: moduleFile.map { URL(fileURLWithPath: $0) })
            let result = try await asset.process(id: id, settings: fields,
                                                 format: destination.pathExtension.lowercased())
            try Task.checkCancellation()
            try result.bytes.write(to: destination, options: .withoutOverwriting)
            print(destination.path)
            if let match = result.match {
                let percent = result.exact == true ? "100" : String(format: "%.2f", min(99.99, match * 100))
                print("Waveform match \(percent)%")
            }
        }
    }
}
