// The Playground's tests on a real iPhone (tests/ios_device), packaged for
// Nimbus' lab iPhone, in two steps around CI's signing (as isomer's
// benchmarks/tools/bench/IOS.swift does for its harness):
//
//   bazel run //tools/device_tests -- unsigned --out <dir>
//       (a Mac) XcodeGen's project built for testing on an iPhone, unsigned:
//       <dir>/tests-products, and its runner app wrapped as
//       <dir>/device-tests-runner.ipa for `sign apple`.
//   bazel run //tools/device_tests -- archive --products <dir>/tests-products \
//       --signed <sign's out folder, with its builds.json> --out <zip>
//       (anywhere) the products with the signed runner put back, zipped with
//       their .xctestrun: what nimbus__xctest runs on the phone.
//
// The app the tests drive is the release's development-signed iPhone app
// (its ios-alpha .ipa), installed on the phone first.

import Foundation

struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

/// Runs `arguments` (the first found on PATH), in `directory`; its output,
/// or a Failure with it when it fails.
@discardableResult
func run(_ arguments: [String], in directory: String? = nil) throws -> String {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    process.arguments = arguments
    if let directory { process.currentDirectoryURL = URL(fileURLWithPath: directory) }
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = pipe
    try process.run()
    let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
        throw Failure("\(arguments.joined(separator: " ")) failed (\(process.terminationStatus)):\n\(output.suffix(4000))")
    }
    return output
}

let files = FileManager.default
/// The test bundle's runner (XcodeGen's UI-testing target's id, with Xcode's .xctrunner).
let runnerBundleID = "com.LoganShire.Playground.tests.device.xctrunner"

/// The workspace: `bazel run`'s, or the working directory.
var workspace: String {
    ProcessInfo.processInfo.environment["BUILD_WORKSPACE_DIRECTORY"] ?? files.currentDirectoryPath
}

/// `path` made absolute against the workspace (bazel run starts elsewhere).
func absolute(_ path: String) -> String {
    path.hasPrefix("/") ? path : "\(workspace)/\(path)"
}

/// The runner app among the products (Debug-iphoneos/*-Runner.app).
func runnerApp(in products: String) throws -> String {
    for folder in try files.contentsOfDirectory(atPath: products) where folder.hasSuffix("-iphoneos") {
        if let app = try files.contentsOfDirectory(atPath: "\(products)/\(folder)").first(where: { $0.hasSuffix("-Runner.app") }) {
            return "\(products)/\(folder)/\(app)"
        }
    }
    throw Failure("no runner app (*-iphoneos/*-Runner.app) in \(products)")
}

/// Every .dSYM under `folder`, removed: no part of an app to install, and
/// `sign apple` can't sign their DWARF files.
func removeDebugSymbols(in folder: String) throws {
    guard let walk = files.enumerator(atPath: folder) else { return }
    var found: [String] = []
    while let relative = walk.nextObject() as? String {
        if relative.hasSuffix(".dSYM") {
            found.append(relative)
            walk.skipDescendants()
        }
    }
    for relative in found { try files.removeItem(atPath: "\(folder)/\(relative)") }
}

/// The project built for testing on an iPhone, unsigned, into `out`.
func unsigned(out: String) throws {
    let project = "\(workspace)/tests/ios_device"
    let work = "\(out)/build"
    try? files.removeItem(atPath: work)
    try files.createDirectory(atPath: work, withIntermediateDirectories: true)
    try run(["xcodegen", "generate", "--spec", "project.yml"], in: project)
    try run(["xcodebuild", "build-for-testing", "-project", "\(project)/PlaygroundDeviceTests.xcodeproj",
             "-scheme", "PlaygroundDeviceTests", "-destination", "generic/platform=iOS",
             "-derivedDataPath", "\(work)/DD",
             "CODE_SIGNING_ALLOWED=NO", "CODE_SIGNING_REQUIRED=NO", "CODE_SIGN_IDENTITY=",
             // No dSYMs: Xcode puts the bundle's beside it in the runner's
             // PlugIns, where it isn't code to sign.
             "DEBUG_INFORMATION_FORMAT=dwarf"])
    let products = "\(out)/tests-products"
    try? files.removeItem(atPath: products)
    try run(["cp", "-R", "\(work)/DD/Build/Products", products])
    let wrap = "\(work)/runner"
    try files.createDirectory(atPath: "\(wrap)/Payload", withIntermediateDirectories: true)
    try run(["cp", "-R", try runnerApp(in: products), "\(wrap)/Payload/"])
    try removeDebugSymbols(in: "\(wrap)/Payload")
    try? files.removeItem(atPath: "\(out)/device-tests-runner.ipa")
    try run(["zip", "-qry", "\(out)/device-tests-runner.ipa", "Payload"], in: wrap)
    try files.removeItem(atPath: work)
    try? files.removeItem(atPath: "\(project)/PlaygroundDeviceTests.xcodeproj")
    print("device-tests: \(products) and \(out)/device-tests-runner.ipa")
}

/// The signed runner's .ipa, by its bundle id in `sign apple`'s builds.json.
func signedRunner(in signed: String) throws -> String {
    let data = try Data(contentsOf: URL(fileURLWithPath: "\(signed)/builds.json"))
    let builds = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] ?? []
    guard let file = builds.first(where: { $0["bundleID"] as? String == runnerBundleID })?["file"] as? String else {
        throw Failure("no \(runnerBundleID) in \(signed)/builds.json")
    }
    return "\(signed)/\(file)"
}

/// The .xctestrun's test targets made to run as Nimbus runs them: Xcode's
/// performance antipattern checker off (it inserts a library of the
/// phone's, /usr/lib/libRPAC.dylib, by a path no zip holds).
func prepare(xctestrun path: String) throws {
    let url = URL(fileURLWithPath: path)
    var format = PropertyListSerialization.PropertyListFormat.xml
    guard var plist = try PropertyListSerialization.propertyList(
        from: Data(contentsOf: url), options: [], format: &format) as? [String: Any] else {
        throw Failure("\(path) isn't a property list of a dictionary")
    }
    func prepared(_ target: [String: Any]) -> [String: Any] {
        var target = target
        for key in ["EnvironmentVariables", "TestingEnvironmentVariables"] {
            var environment = target[key] as? [String: String] ?? [:]
            if environment["DYLD_INSERT_LIBRARIES"]?.contains("libRPAC") == true {
                environment["DYLD_INSERT_LIBRARIES"] = nil
            }
            target[key] = environment.filter { !$0.key.hasPrefix("PERFC_") }
        }
        target["UITargetAppPerformanceAntipatternCheckerEnabled"] = false
        return target
    }
    if var configurations = plist["TestConfigurations"] as? [[String: Any]] {
        for index in configurations.indices {
            let targets = configurations[index]["TestTargets"] as? [[String: Any]] ?? []
            configurations[index]["TestTargets"] = targets.map(prepared)
        }
        plist["TestConfigurations"] = configurations
    } else {
        for (key, value) in plist where key != "__xctestrun_metadata__" {
            if let target = value as? [String: Any] { plist[key] = prepared(target) }
        }
    }
    try PropertyListSerialization.data(fromPropertyList: plist, format: format, options: 0).write(to: url)
}

/// The products with the signed runner, zipped for nimbus__xctest.
func archive(products: String, signed: String, out: String) throws {
    let work = NSTemporaryDirectory() + "device-tests-\(UUID().uuidString.prefix(8))"
    defer { try? files.removeItem(atPath: work) }
    let copy = "\(work)/products"
    try files.createDirectory(atPath: work, withIntermediateDirectories: true)
    try run(["cp", "-R", products, copy])
    let runner = try runnerApp(in: copy)
    try run(["unzip", "-q", try signedRunner(in: signed), "-d", "\(work)/signed"])
    guard let app = try files.contentsOfDirectory(atPath: "\(work)/signed/Payload").first(where: { $0.hasSuffix(".app") }) else {
        throw Failure("no app in the signed runner's Payload")
    }
    try files.removeItem(atPath: runner)
    try run(["cp", "-R", "\(work)/signed/Payload/\(app)", runner])
    let runs = try files.contentsOfDirectory(atPath: copy).filter { $0.hasSuffix(".xctestrun") }
    guard runs.count == 1, let xctestrun = runs.first else {
        throw Failure("\(copy) has \(runs.count) .xctestrun files, not one")
    }
    try prepare(xctestrun: "\(copy)/\(xctestrun)")
    try? files.removeItem(atPath: out)
    // -y keeps a bundle's own links (a framework's Versions) as links.
    try run(["zip", "-qry", out, "."], in: copy)
    print("device-tests: \(out)")
}

/// `--name value` from `arguments`.
func option(_ name: String, in arguments: [String]) throws -> String {
    guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else {
        throw Failure("\(name) <value> is needed")
    }
    return arguments[index + 1]
}

let usage = """
usage: device_tests unsigned --out <dir>
       device_tests archive --products <dir> --signed <dir> --out <zip>
"""

do {
    let arguments = Array(CommandLine.arguments.dropFirst())
    switch arguments.first {
    case "unsigned":
        try unsigned(out: absolute(try option("--out", in: arguments)))
    case "archive":
        try archive(products: absolute(try option("--products", in: arguments)),
                    signed: absolute(try option("--signed", in: arguments)),
                    out: absolute(try option("--out", in: arguments)))
    default:
        FileHandle.standardError.write(Data((usage + "\n").utf8))
        exit(2)
    }
} catch {
    FileHandle.standardError.write(Data("device-tests: \(error)\n".utf8))
    exit(1)
}
