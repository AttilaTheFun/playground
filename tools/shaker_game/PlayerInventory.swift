import ArgumentParser
import Foundation

enum PlayerInventory {
    struct Pin: Decodable { let reactorSHA256: String }

    /// Compare the complete file list and all hashes twice, once on the
    /// isolated build and once at the final locations in the combined site.
    static func check(_ root: URL, folders: [String], manifest: String) throws {
        let files = FileManager.default
        let paths = try folders.flatMap { folder in
            let directory = root.appendingPathComponent(folder)
            return try files.subpathsOfDirectory(atPath: directory.path).compactMap { child -> String? in
                let path = directory.appendingPathComponent(child).path
                let type = try files.attributesOfItem(atPath: path)[.type] as? FileAttributeType
                if type == .typeDirectory { return nil }
                guard type == .typeRegular else { throw ValidationError("Unexpected player entry.") }
                return folder.isEmpty ? child : folder + "/" + child
            }
        }.sorted()
        guard paths.count == 16 else { throw ValidationError("Expected 13 player files and three compilers.") }
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sha256sum")
        process.currentDirectoryURL = root
        process.arguments = ["--"] + paths
        process.standardOutput = pipe
        try process.run()
        let actual = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let expected = try Data(contentsOf: URL(fileURLWithPath: manifest))
        let metadata = root.appendingPathComponent("play/ftls.json")
        let digest = try JSONDecoder().decode(PlayerInventory.Pin.self, from: Data(contentsOf: metadata)).reactorSHA256
        let runtimes = paths.filter { $0.hasPrefix("runtime/ftls/") }
        guard process.terminationStatus == 0, actual == expected, runtimes.count == 3,
              runtimes.contains("runtime/ftls/\(digest)/ftls.wasm"),
              runtimes.allSatisfy({ path in
                  let parts = path.split(separator: "/")
                  guard parts.count == 4, parts[2].count == 64, parts[3] == "ftls.wasm" else { return false }
                  return actual.range(of: Data("\(parts[2])  \(path)\n".utf8)) != nil
              }) else {
            throw ValidationError("Player differs from the reviewed inventory. Actual files\n" +
                                  String(decoding: actual, as: UTF8.self))
        }
    }
}
