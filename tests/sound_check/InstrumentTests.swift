import Foundation
import Testing

// Each setting owns an independent scratch directory. Let Swift Testing run
// the three settings concurrently without sharing an output or skipping a file.
@Test(arguments: ["compact", "balanced", "detailed"])
func everyQualityRebuildsEveryRecording(quality: String) throws {
    try withScratch { scratch in
        let manifest = try String(contentsOfFile: "tools/sound_check/Instruments.tsv", encoding: .utf8)
        let groups = ["train", "test", "confirm"]
        var names = [String: Set<String>]()
        var digests = Set<String>()
        var checks = ""
        for group in groups {
            try FileManager.default.createDirectory(at: scratch.appendingPathComponent(group), withIntermediateDirectories: false)
        }
        for line in manifest.split(separator: "\n") {
            let fields = line.split(separator: "\t")
            try #require(fields.count == 4)
            let group = String(fields[0]), name = String(fields[1]), digest = String(fields[2])
            try #require(groups.contains(group) && name.allSatisfy(\.isLetter))
            try #require(names[group, default: []].insert(name).inserted)
            try #require(digests.insert(digest).inserted)
            let path = group + "/" + name + ".wav"
            let original = URL(fileURLWithPath: "tests/sound_check/recordings/" + path)
            let input = scratch.appendingPathComponent(path)
            // Stage regular files, including from a runfiles symlink tree.
            try Data(contentsOf: original).write(to: input, options: .withoutOverwriting)
            checks += "\(digest)  \(input.path)\n"
        }
        // Recheck the actual inputs even if Bazel used an overridden repository.
        let verification = scratch.appendingPathComponent("checks.sha256")
        try Data(checks.utf8).write(to: verification)
        try run(["--check", "--quiet", "--strict", verification.path], executable: "/usr/bin/sha256sum")
        let instruments = try #require(names["train"])
        try #require(instruments.count == 10)
        for group in groups {
            try #require(names[group] == instruments)
            try benchmark(scratch.appendingPathComponent(group), detail: quality, names: instruments, exact: false)
        }
    }
}
