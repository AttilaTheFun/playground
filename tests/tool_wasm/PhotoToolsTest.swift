import Foundation
import Testing

/// Build a standalone package with the same host compiler and editor SDK
/// shipped in the app. Replay WasmKit's exact requests in isolated Chromium
/// workers without a web server, network access or a prebuilt guest.
@Test func photoToolsAcrossHosts() throws {
    let env = ProcessInfo.processInfo.environment
    let root = URL(fileURLWithPath: try #require(env["TEST_SRCDIR"]))
        .appendingPathComponent(try #require(env["TEST_WORKSPACE"]))
    let fm = FileManager.default
    let work = URL(fileURLWithPath: "/tmp/photo-" + UUID().uuidString)
    try fm.createDirectory(at: work, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? fm.removeItem(at: work) }
    let package = work.appendingPathComponent("PhotoTools")
    let site = Site(root: work.appendingPathComponent("site"))
    let module = site.root.appendingPathComponent("Tint.wasm")
    let exchanges = site.root.appendingPathComponent("proof.json")
    func copy(_ path: String, to url: URL) throws {
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(contentsOf: root.appendingPathComponent(path)).write(to: url)
    }
    // Bazel's runfiles are links. A real user grant contains regular files.
    for name in ["Package.swift", "Editor.swift", "Sources/PhotoTools/Tint.swift",
                 "Sources/PhotoTools/TintControls.swift", "Tests/PhotoToolsTests/TintTests.swift"] {
        try copy("tests/tool_wasm/PhotoTools/" + name, to: package.appendingPathComponent(name))
    }
    for script in ["guest_editor.js", "guest_editor_worker.js"] {
        try copy("web/shaker_web_application/" + script, to: site.root.appendingPathComponent(script))
    }
    func run(_ name: String, _ args: [String]) throws {
        let tool = Process()
        tool.executableURL = root.appendingPathComponent(name).resolvingSymlinksInPath()
        tool.arguments = args
        try tool.run()
        tool.waitUntilExit()
        guard tool.terminationReason == .exit, tool.terminationStatus == 0 else {
            throw Failure("\(name) exited \(tool.terminationStatus)")
        }
    }
    // Model linux/shaker_linux_application/package.sh. The test executable
    // already links the same toolchain runtime. Use only its declared
    // runfiles, with no dependence on a system Swift installation.
    let runtimes = try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        .filter { $0.lastPathComponent.hasPrefix("_solib_") }
        .flatMap { try fm.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil) }
        .filter { fm.fileExists(atPath: $0.appendingPathComponent("libswiftCore.so").path) }
    try #require(runtimes.count == 1)
    try fm.createSymbolicLink(at: work.appendingPathComponent("lib"), withDestinationURL: runtimes[0])
    let compiler = work.appendingPathComponent("shaker_toolchain")
    let built = root.appendingPathComponent("shared/compiler/toolchain/shaker_toolchain")
    try fm.createSymbolicLink(at: compiler, withDestinationURL: built)
    try run("shaker", [
        "build-tool", "--package", package.path, "--module", "PhotoTools", "--tool", "Tint",
        "--source", "Sources/PhotoTools/Tint.swift", "--source", "Sources/PhotoTools/TintControls.swift",
        "--shaker-path", root.path,
        "--macro-plugin", root.appendingPathComponent("ShakerEditorMacros").resolvingSymlinksInPath().path,
        "--swift-bin", compiler.appendingPathComponent("usr/bin").path,
        "--wasm-root", compiler.appendingPathComponent("data").path,
        "--shaker-sdk", root.appendingPathComponent("apple/shaker_ios_application/shaker_sdk").path,
        "--output", module.path,
    ])
    try run("tests/tool_wasm/prove", [module.path, package.path, exchanges.path])
    let palette = work.appendingPathComponent("Palette")
    try run("tests/tool_wasm/fixture", [package.appendingPathComponent("Editor.swift").path, palette.path])
    let archive = work.appendingPathComponent("Palette.zip")
    try run("shaker", ["tool", "pack", "PhotoTools.Tint", "--package", palette.path,
                       "--module-file", module.path, "--output", archive.path])
    #expect(fm.fileExists(atPath: archive.path))

    let html = """
    <!doctype html><link rel="icon" href="data:,"><script type="module">
    import {createGuestEditor} from "./guest_editor.js";
    const guest = createGuestEditor();
    const records = await (await fetch("proof.json")).json();
    const file = new FileReader();
    const blob = await (await fetch("Tint.wasm")).blob();
    const data = await new Promise((resolve, reject) => {
        file.onload = () => resolve(file.result.split(",")[1]);
        file.onerror = () => reject(file.error);
        file.readAsDataURL(blob);
    });
    window.replay = i => guest.tool("trial-" + i, data, records[i].input, 10000);
    </script>
    """
    try Data(html.utf8).write(to: site.root.appendingPathComponent("index.html"))
    let page = try Chrome(path: Chrome.executable(), site: site, work: work)
    defer { page.close() }
    try page.open(downloads: work)
    try page.send("Page.navigate", ["url": Site.address])
    try Editor(page: page).wait("!!window.replay", for: "loading the compiled tool", timeout: 40)
    let proof = try JSONDecoder().decode([[String: Data]].self, from: Data(contentsOf: exchanges))
    try #require(proof.count == 4)
    for (index, record) in proof.enumerated() {
        let value = try #require(try page.evaluate("window.replay(\(index))") as? String)
        let result = try message(#require(Data(base64Encoded: value)))
        let expected = try message(#require(record["expected"]))
        #expect(result.header.isEqual(expected.header))
        #expect(result.payload == expected.payload)
    }
}

private func message(_ data: Data) throws -> (header: NSDictionary, payload: Data) {
    try #require(data.count >= 4)
    let end = 4 + Int(data.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self).littleEndian })
    try #require(end <= data.count)
    let header = try #require(try JSONSerialization.jsonObject(with: data[4..<end]) as? NSDictionary)
    try #require(header["length"] as? Int == data.count - end)
    return (header, Data(data.dropFirst(end)))
}
