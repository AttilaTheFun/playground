import Foundation
import ShakerWorkspace
import Testing

@Test func theWindowsCapturesAreRealAndIsolated() throws {
    let check = Process()
    check.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    let env = ProcessInfo.processInfo.environment
    check.currentDirectoryURL = URL(fileURLWithPath: try #require(env["TEST_SRCDIR"]))
        .appendingPathComponent(try #require(env["TEST_WORKSPACE"])).appendingPathComponent("tools/proof")
    check.arguments = ["python3", "-B", "-m", "unittest", "windows_profile_test"]
    try check.run()
    check.waitUntilExit()
    #expect(check.terminationStatus == 0)
}

@Test func theWallpaperCanArriveAfterTheFirstLaunch() throws {
    // Exercise the capture script's decision on tiny grayscale pictures.
    // The simulator and Pillow are only needed to take real screenshots.
    let check = Process()
    check.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    let env = ProcessInfo.processInfo.environment
    check.currentDirectoryURL = URL(fileURLWithPath: try #require(env["TEST_SRCDIR"]))
        .appendingPathComponent(try #require(env["TEST_WORKSPACE"])).appendingPathComponent("tools/proof")
    check.arguments = ["python3", "-IBc", """
        import runpy
        settle = runpy.run_path("proof.py")["settled_home"]
        bare, paper, app = [bytes([0, 255, x, x]) for x in (0, 100, 200)]
        assert settle(bare, bare, True, None, None) == bare
        assert settle(app, app, True, bare, app) is None
        near = bytes([0, 255, 186, 186])
        assert settle(near, near, True, bare, app) is None
        edge = bytes([0, 255, 184, 184])
        assert settle(edge, edge, True, bare, app) == edge
        assert settle(app, paper, True, bare, app) is None
        assert settle(paper, paper, True, bare, app) == paper
        assert settle(app, app, True, paper, app) is None
        assert settle(paper, paper, True, paper, app) == paper
        assert settle(bare, bare, True, paper, None) is None
        assert settle(bytes(4), bytes(4), False, paper, app) is None
        """]
    try check.run()
    check.waitUntilExit()
    #expect(check.terminationStatus == 0)
}

@Test func crashEvidenceIsForThisAppOnThisDeviceInThisLaunch() {
    let id = UUID().uuidString
    func report(_ path: String) -> Data {
        Data("{}\n{\"pid\":232,\"procPath\":\"\(path)\"}".utf8)
    }
    let path = "/Library/Developer/CoreSimulator/Devices/\(id)/data/Containers/Bundle/Application/A/Shaker.app/Shaker"
    #expect(ProjectStartup.matchesIncident(report(path), udid: id, pid: 232))
    #expect(!ProjectStartup.matchesIncident(report(path), udid: id, pid: 231))
    #expect(!ProjectStartup.matchesIncident(report(path), udid: UUID().uuidString, pid: 232))
    #expect(!ProjectStartup.matchesIncident(report("/Applications/Shaker.app/Shaker"), udid: id, pid: 232))
    #expect(!ProjectStartup.matchesIncident(report(path + "Preview"), udid: id, pid: 232))
    #expect(!ProjectStartup.matchesIncident(Data("bad report".utf8), udid: id, pid: 232))
}

@Test func onlyTheCreatingProcessMayResetItsDisposableProofSimulator() throws {
    let id = UUID().uuidString
    func devices(name: String = "proof-200", state: String = "Booted") throws -> Data {
        try JSONEncoder().encode(["devices": ["iOS": [["udid": id, "name": name, "state": state]]]])
    }
    let disposable = try devices()
    #expect(ProjectStartup.owns(id, devices: disposable, parent: 200))
    #expect(!ProjectStartup.owns(id, devices: disposable, parent: 201))
    #expect(!ProjectStartup.owns(UUID().uuidString, devices: disposable, parent: 200))
    #expect(!ProjectStartup.owns("booted", devices: disposable, parent: 200))
    #expect(try !ProjectStartup.owns(id, devices: devices(name: "iPhone 17"), parent: 200))
    #expect(try !ProjectStartup.owns(id, devices: devices(state: "Shutdown"), parent: 200))
    #expect(!ProjectStartup.owns(id, devices: Data(), parent: 200))
}

@Test(arguments: [false, true])
func startupNeedsActualRowsAndIntactProjects(upgrading: Bool) throws {
    let files = FileManager.default
    let home = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try files.createDirectory(at: home, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: home) }
    let root = home.appendingPathComponent("Library/Application Support/shaker")
    let phase: ProjectStartup.Phase = upgrading ? .upgrade : .first
    let stamp = UUID()
    func check(_ phase: ProjectStartup.Phase, _ id: UUID, prepare: Bool = false) throws {
        try ProjectStartup(home: home.path, phase: phase, stamp: id, prepare: prepare).run(timeout: 0)
    }
    func report(_ id: UUID, rows: [String], errors: [String] = []) throws {
        let receipt = try JSONEncoder().encode(["rows": rows, "errors": errors])
        try receipt.write(to: root.appendingPathComponent(".startup-\(id.uuidString).json"), options: .atomic)
    }

    try check(phase, stamp, prepare: true)
    var contents = try ProjectTemplate.app.files(named: "Examples")
    for target in ["LivingRoom", "PocketWatch", "FallingVase", "Slalom", "Game2048", "Pokedex", "MapExplorer",
                   "HackerNews", "DatePlanner", "LivingTypography", "MemeCreator"] {
        contents["Sources/" + target + "/App.swift"] = Data("// Entry".utf8)
    }
    contents["Sources/Slalom/Course.swift"] = Data("// Ski".utf8)
    contents["Sources/LivingRoom/LivingRoom.swift"] = Data("// Room".utf8)
    _ = try ProjectBundle.installOnce(in: root) { try ProjectExport.zip(contents) }
    let rows = ["Examples"]
    try report(stamp, rows: [])
    #expect(throws: ProjectStartup.Issue.examples) { try check(phase, stamp) }
    try report(stamp, rows: rows, errors: ["Examples"])
    #expect(throws: ProjectStartup.Issue.install) { try check(phase, stamp) }
    try report(stamp, rows: rows)
    try check(phase, stamp)
    #expect(throws: ProjectStartup.Issue.missingSource) {
        try ProjectStartup(home: home.path, phase: phase, stamp: stamp, prepare: false, expectsEditor: true)
            .run(timeout: 0)
    }
    #expect(throws: ProjectStartup.Issue.stale) { try check(phase, stamp, prepare: true) }
    #expect(throws: ProjectStartup.Issue.dirty) { try check(.upgrade, UUID(), prepare: true) }
    if upgrading {
        try report(stamp, rows: ["Retired", "Examples"])
        #expect(throws: ProjectStartup.Issue.previous) { try check(phase, stamp) }
        try report(stamp, rows: rows)
        try Data().write(to: root.appendingPathComponent("BundledProjects/Examples/Slalom/Main.swift"))
        #expect(throws: ProjectStartup.Issue.modified) { try check(phase, stamp) }
    } else {
        let next = UUID()
        try check(.second, next, prepare: true)
        #expect(throws: ProjectStartup.Issue.timeout) { try check(.second, next) }
        try report(next, rows: rows)
        try check(.second, next)
        try files.removeItem(at: root.appendingPathComponent("Projects/Examples/Editor.swift"))
        #expect(throws: ProjectStartup.Issue.incomplete) { try check(.second, next) }
    }
}
