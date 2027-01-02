import Foundation
#if canImport(ShakerWorkspace)
import ShakerWorkspace
#endif
import Testing

private let manager = FileManager.default

@Test func macGalleryWaitsForEveryThumbnail() {
    let centres = [(100, 52), (162, 52), (224, 52), (286, 52), (100, 107), (162, 107)]
    let ready = MacGallery.ready { _, _ in (95, 102, 116) }
    #expect(ready)
    for (cx, cy) in centres {
        let partial = MacGallery.ready { x, y in
            guard abs(x - cx) <= 24 && abs(y - cy) <= 14 else { return (95, 102, 116) }
            if abs(x - cx) < 4 && abs(y - cy) < 4 { return (0, 122, 255) }
            return (220, 220, 220)
        }
        #expect(!partial)
    }
}

@Test func timedOutReviewStepsFailAndCloseTheirPrivateLog() throws {
    let root = try ReviewFiles.temporary("review-test")
    defer { try? manager.removeItem(at: root) }
    let tools = ReviewTools(work: root)
    #expect(throws: ReviewFailure.self) {
        try tools.run("env", ["/bin/sleep", "1"], seconds: 0.05)
    }
    #expect(try manager.contentsOfDirectory(atPath: root.path).isEmpty)
}

@Test(arguments: ["Game2048", "Pokedex"])
func macReviewUsesOnlyVerifiedSources(_ module: String) throws {
    let root = try ReviewFiles.temporary("review-test")
    defer { try? manager.removeItem(at: root) }
    let document = root.appendingPathComponent("Example.shaker")
    let archive = root.appendingPathComponent("Examples.zip")
    let extra = "Sources/\(module)/Unreviewed.swift"
    let path = "Sources/\(module)/App.swift"
    var inputs = ["Package.swift": Data("fatalError()".utf8), extra: Data("print(0)".utf8)]
    try manager.createDirectory(at: root.appendingPathComponent("Sources/\(module)"), withIntermediateDirectories: true)
    for name in try #require(MacPackages.modules[module]) {
        let key = "Sources/\(module)/" + name
        inputs[key] = Data("// \(name)\n".utf8)
        try inputs[key]?.write(to: root.appendingPathComponent(key))
    }
    func stage() throws -> [String: Data] {
        try MacPackages.stage(shipped: archive, checkout: root, document: document, module: module)
    }
    var different = inputs
    different[path] = Data("changed".utf8)
    try ProjectExport.zip(different).write(to: archive)
    #expect(throws: ReviewFailure.self) { try stage() }
    #expect(!manager.fileExists(atPath: document.path))
    try ProjectExport.zip(inputs).write(to: archive)
    let original = try stage()
    let expected = Set(inputs.keys).subtracting([extra]).union(["Editor.swift"])
    #expect(Set(original.keys) == expected)
    #expect(original["Package.swift"] != inputs["Package.swift"])
    #expect(throws: (any Error).self) { try stage() }
    try MacPackages.verify(document: document, original: original)

    func changed() {
        #expect(throws: (any Error).self) { try MacPackages.verify(document: document, original: original) }
    }
    let file = document.appendingPathComponent(path)
    try Data("changed".utf8).write(to: file)
    changed()
    try manager.removeItem(at: file)
    changed()
    try manager.createSymbolicLink(at: file, withDestinationURL: root.appendingPathComponent(path))
    changed()
    try manager.removeItem(at: file)
    try inputs[path]?.write(to: file)
    try Data().write(to: document.appendingPathComponent(extra))
    changed()
    try manager.removeItem(at: document.appendingPathComponent(extra))
    let folder = document.appendingPathComponent("Sources")
    try manager.removeItem(at: folder)
    try manager.createSymbolicLink(at: folder, withDestinationURL: root.appendingPathComponent("Sources"))
    changed()
}

@Test func onlyAnEmptyHostCanRunWithoutHardwareAudio() throws {
    #expect(try CompactReview.sessionOnly(deviceStatus: 0, bytes: 0, outputStatus: 0, output: 0))
    #expect(try !CompactReview.sessionOnly(deviceStatus: 0, bytes: 4, outputStatus: 0, output: 0))
    #expect(try !CompactReview.sessionOnly(deviceStatus: 0, bytes: 0, outputStatus: 0, output: 2))
    for (status, size, output) in [(Int32(-1), UInt32(0), Int32(0)), (0, 2, 0), (0, 0, 1)] {
        #expect(throws: ReviewFailure.self) {
            try CompactReview.sessionOnly(deviceStatus: status, bytes: size, outputStatus: output, output: 0)
        }
    }
}

@Test func compactOwnershipAndCleanupAreBoundToOneBorrowedDevice() throws {
    let id = UUID().uuidString
    let device = ["udid": id, "state": "Booted", "name": "proof-42"]
    var events = [String]()
    func run(_ list: [[String: String]], parent: Int32 = 42) throws {
        try CompactReview.borrowed(id, devices: JSONEncoder().encode(["devices": ["iOS": list]]), parent: parent) {
            events.append("terminate")
        } exercise: {
            events.append("run")
            throw ReviewFailure("failed to launch")
        }
        events.append("import")
    }
    #expect(throws: ReviewFailure.self) { try run([device], parent: 43) }
    #expect(throws: ReviewFailure.self) { try run([device, device]) }
    #expect(throws: ReviewFailure.self) { try run([]) }
    for (key, value) in [("name", "iPhone"), ("state", "Shutdown"), ("udid", UUID().uuidString)] {
        var other = device
        other[key] = value
        #expect(throws: ReviewFailure.self) { try run([other]) }
    }
    #expect(events.isEmpty)
    #expect(throws: ReviewFailure.self) { try run([device]) }
    #expect(events == ["run", "terminate"])
}

@Test func compactRequiresSuccessfulXcodeResultAndAllThreeTests() throws {
    let build = Data("** TEST SUCCEEDED **".utf8)
    let summary = Data(#"{"result":"Passed","passedTests":3}"#.utf8)
    try CompactReview.check(summary: summary, build: build)
    #expect(throws: ReviewFailure.self) { try CompactReview.check(summary: summary, build: Data()) }
    for text in [#"{"result":"Failed","passedTests":3}"#, #"{"result":"Passed","passedTests":2}"#] {
        #expect(throws: ReviewFailure.self) { try CompactReview.check(summary: Data(text.utf8), build: build) }
    }
    #expect(try CompactReview.runtime("27.2") == ["com.apple.CoreSimulator.SimRuntime.iOS-27-2"])
    #expect(try CompactReview.runtime("") == [])
    for version in ["..", "27.x", "27.", "--runtime"] {
        #expect(throws: ReviewFailure.self) { try CompactReview.runtime(version) }
    }
}

@Test func compactPicturesRequireDistinctDetailedImagesInManifestOrder() throws {
    let root = try ReviewFiles.temporary("review-test")
    defer { try? manager.removeItem(at: root) }
    let shots = root.appendingPathComponent("shots")
    let destination = root.appendingPathComponent("captures")
    try ReviewFiles.directory(shots)
    var entries = [[String: String]]()
    for (index, screen) in CompactPictures.screens.enumerated() {
        let filename = "\(index).png"
        entries.append(["suggestedHumanReadableName": screen.0 + "_0_123.png", "exportedFileName": filename])
        try Data([UInt8(index)]).write(to: shots.appendingPathComponent(filename))
    }
    entries.append(["suggestedHumanReadableName": "01-projects-tree_0_123.txt", "exportedFileName": "tree.txt"])
    func collect(_ list: [[String: String]], range: UInt8 = 9, repeating: Bool = false) throws -> [CompactPictures.Shot] {
        let json = try JSONEncoder().encode([["attachments": Array(list.dropFirst())], ["attachments": [list[0]]]])
        try json.write(to: shots.appendingPathComponent("manifest.json"))
        return try CompactPictures.collect(results: root, destination: destination) { input in
            var pixels = Data(repeating: repeating ? 0 : input[0], count: 60 * 130)
            pixels[0] = 255
            pixels[16 * 60 + 8] += range
            return pixels
        }
    }
    #expect(throws: ReviewFailure.self) { try collect(entries + [entries[0]]) }
    #expect(throws: ReviewFailure.self) { try collect(Array(entries.dropFirst())) }
    #expect(throws: ReviewFailure.self) { try collect(entries, range: 8) }
    #expect(throws: ReviewFailure.self) { try collect(entries, repeating: true) }
    for name in ["20-live-trace", "21-reconstruction"] {
        #expect(throws: ReviewFailure.self) {
            try collect(entries.filter { $0["suggestedHumanReadableName"]?.hasPrefix(name) == false })
        }
    }
    try manager.createSymbolicLink(at: shots.appendingPathComponent("link.png"),
                                   withDestinationURL: shots.appendingPathComponent("0.png"))
    for name in ["../other.png", shots.appendingPathComponent("0.png").path, "link.png", "missing.png", "0.jpg"] {
        var invalid = entries
        invalid[0]["exportedFileName"] = name
        #expect(throws: ReviewFailure.self) { try collect(invalid) }
    }
    #expect(!manager.fileExists(atPath: destination.path))
    let items = try collect(entries)
    #expect(items.map(\.capture) == ["projects.png", "project.png", "studio.png", "editor.png",
                                    "terminal.png", "game2048.png", "pokedex.png",
                                    "live-trace.png", "reconstruction.png"])
    #expect(try Data(contentsOf: destination.appendingPathComponent("game2048.png")) == Data([5]))
}

@Test func upgradeChecksTheActualRowsAndEditor() throws {
    let old = Data(#"{"rows":["Orbit","Examples"],"errors":[]}"#.utf8)
    let fresh = Data(#"{"rows":["Examples"],"opened":["source"],"errors":[]}"#.utf8)
    let bad = Data(#"{"rows":["Examples"],"opened":["source"],"errors":["Examples"]}"#.utf8)
    #expect(try UpgradeProfile.ready(old, previous: true))
    #expect(try !UpgradeProfile.ready(old, previous: false))
    #expect(try !UpgradeProfile.ready(fresh, previous: true))
    #expect(try UpgradeProfile.ready(fresh, previous: false))
    #expect(throws: ReviewFailure.self) { try UpgradeProfile.ready(bad, previous: false) }
}

@Test func upgradeRequiresEachOldAndNewFileTheBackupAndFlight() throws {
    let root = try ReviewFiles.temporary("review-test")
    defer { try? manager.removeItem(at: root) }
    let profile = UpgradeProfile(home: root.appendingPathComponent("home"))
    try profile.prepare()
    #expect(throws: (any Error).self) { try profile.prepare() }
    var originals = [String: Data]()
    var paths = [profile.home.appendingPathComponent(UpgradeProfile.preferences)]
    for path in [UpgradeProfile.old, UpgradeProfile.game, UpgradeProfile.fresh] {
        let file = profile.root.appendingPathComponent(path)
        try manager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data([0x00, 0xFE]).write(to: file)
        paths.append(file)
        if path != UpgradeProfile.fresh {
            originals[path] = try profile.edit(path, comment: "Edited")
            let copy = profile.backup.appendingPathComponent("shaker/" + path)
            try manager.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
            try manager.copyItem(at: file, to: copy)
            paths.append(copy)
        }
    }
    let marker = profile.backup.appendingPathComponent(".complete")
    try Data("Shaker 0.75\n".utf8).write(to: marker)
    paths.append(marker)
    let fresh = try profile.edit(UpgradeProfile.fresh, comment: "New edit")
    try profile.verify(originals, fresh: fresh)
    for path in paths {
        let expected = try Data(contentsOf: path)
        try Data("changed".utf8).write(to: path)
        #expect(throws: (any Error).self) { try profile.verify(originals, fresh: fresh) }
        try expected.write(to: path)
    }
    try profile.verify(originals, fresh: fresh)
    let replaced = try PropertyListSerialization.data(fromPropertyList: [UpgradeProfile.key: "another flight"],
                                                        format: .binary, options: 0)
    try replaced.write(to: profile.home.appendingPathComponent(UpgradeProfile.preferences))
    #expect(throws: ReviewFailure.self) { try profile.verify(originals, fresh: fresh) }
}
