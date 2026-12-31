import Foundation
import Testing

private let orbitFiles = [
    "Package.swift": """
    // swift-tools-version: 6.2
    import PackageDescription
    let package = Package(name: "Examples", products: [.executable(name: "Orbit", targets: ["Orbit"])],
        targets: [.executableTarget(name: "Orbit", path: "Orbit")])
    """,
    "LICENSE": "Copyright © Orbit\r\n",
    "OrbitCredits.txt": "\u{feff}Cafe\u{301} ☄️\r\n",
    "Orbit/OrbitApp.swift": "import SwiftUI\n@main struct OrbitApp: App {}\n",
    "Orbit/SolarSystem.swift": "struct SolarSystem {}\n",
    "Orbit/Abilities/Gravity.swift": "// original\n",
    "Orbit/Abilities/OpeningSettings.swift": "enum OpeningSettings { static let changes: [FlightTuning] = [] }\n",
]

private func orbitZIP(_ files: [String: String] = orbitFiles) throws -> Data {
    try #require(SourcePackage.archive(files, remix: FlightRemix(source: "// Test", state: Flight())))
}

@Test func swiftZIPImportPreservesSourceBytesAndGeneratedTuning() throws {
    let source = """
    // Seconde poussée 🚀
    public func gravityV1(_ speed: Float, _ gravity: Float, _ energy: Float, _ airborne: Float) -> Float {
        return airborne * 4
    }
    """ + "\r\n"
    var flight = Flight()
    flight.apply(.init(property: .gravity, value: 4.25, planet: .frost))
    let remix = FlightRemix(source: source, state: flight)
    let archive = try #require(SourcePackage.archive(orbitFiles, remix: remix))
    var expected = orbitFiles
    expected[FlightRemix.path] = source
    expected[OrbitOpeningSettings.path] = remix.setup
    // Sliced Data can have a nonzero start index.
    let actual = try OrbitSourceArchive.read((Data([0]) + archive).dropFirst())
    #expect(actual.mapValues { Data($0.utf8) } == expected.mapValues { Data($0.utf8) })
    let stock = try OrbitSourceArchive.read(orbitZIP())
    #expect(stock[OrbitOpeningSettings.path] == orbitFiles[OrbitOpeningSettings.path])
}

@Test func swiftZIPImportChecksBothHeadersAndEveryBoundary() throws {
    let archive = try orbitZIP()
    let directory = try #require(archive.range(of: Data([80, 75, 1, 2]))).lowerBound
    let end = archive.count - 22
    for offset in [0, 6, 8, 14, 22, 28, 30, 30 + "Examples/LICENSE".utf8.count,
                   directory, directory + 16, directory + 32, directory + 38, directory + 42,
                   directory + 46, end, end + 4, end + 8, end + 12, end + 16, end + 20] {
        var broken = archive
        broken[offset] ^= 1
        #expect(throws: OrbitSourceArchive.Failure.self) { try OrbitSourceArchive.read(broken) }
    }
    for bytes in [Data(), archive.prefix(21), archive.dropLast(), archive + Data([0])] {
        #expect(throws: OrbitSourceArchive.Failure.invalid) { try OrbitSourceArchive.read(bytes) }
    }
    var compressed = archive
    compressed[8] = 8
    compressed[directory + 10] = 8
    #expect(throws: OrbitSourceArchive.Failure.invalid) { try OrbitSourceArchive.read(compressed) }
}

@Test func swiftZIPImportRejectsOversizedAndUnrepresentableFields() throws {
    let archive = try orbitZIP()
    let end = archive.count - 22
    var offset = archive
    offset.replaceSubrange((end + 16)..<(end + 20), with: [UInt8](repeating: 255, count: 4))
    #expect(throws: OrbitSourceArchive.Failure.invalid) { try OrbitSourceArchive.read(offset) }
    var sizes = archive
    sizes.replaceSubrange(18..<26, with: [UInt8](repeating: 255, count: 8))
    #expect(throws: OrbitSourceArchive.Failure.tooLarge) { try OrbitSourceArchive.read(sizes) }
    var count = archive
    count.replaceSubrange((end + 8)..<(end + 12), with: [1, 4, 1, 4])
    #expect(throws: OrbitSourceArchive.Failure.tooLarge) { try OrbitSourceArchive.read(count) }
    #expect(throws: OrbitSourceArchive.Failure.tooLarge) {
        try OrbitSourceArchive.read(Data(count: OrbitSourceArchive.byteLimit + 1))
    }
}

@Test func swiftZIPImportRejectsUnsafeDuplicateOrOutOfOrderPaths() throws {
    var files = orbitFiles
    files["Orbit/AB/A.swift"] = ""
    files["Orbit/AB/B.swift"] = ""
    let archive = try orbitZIP(files)
    for replacement in ["Orbit/../B.swift", "Orbit/AB/A.swift", "Orbit/AB/0.swift", "Orbit/AB\\B.swift"] {
        var bad = archive
        // Change both copies of the name while keeping all offsets and checksums valid.
        for _ in 0..<2 {
            let range = try #require(bad.range(of: Data("Orbit/AB/B.swift".utf8)))
            bad.replaceSubrange(range, with: replacement.utf8)
        }
        #expect(throws: OrbitSourceArchive.Failure.unsafePath) { try OrbitSourceArchive.read(bad) }
    }
}

@Test func swiftZIPImportChecksRequiredFilesAndStrictUTF8() throws {
    var files = orbitFiles
    files["LICENSE"] = nil
    let incomplete = try orbitZIP(files)
    #expect(throws: OrbitSourceArchive.Failure.incomplete) { try OrbitSourceArchive.read(incomplete) }
    files["LICENSE"] = "\0"
    let nul = try orbitZIP(files)
    #expect(throws: OrbitSourceArchive.Failure.invalidText) { try OrbitSourceArchive.read(nul) }

    // The first entry is LICENSE. CRC-32 for the single byte FF is FF000000.
    var invalid = nul
    let directory = try #require(invalid.range(of: Data([80, 75, 1, 2]))).lowerBound
    invalid[30 + "Examples/LICENSE".utf8.count] = 255
    for start in [14, directory + 16] {
        invalid.replaceSubrange(start..<(start + 4), with: [0, 0, 0, 255])
    }
    #expect(throws: OrbitSourceArchive.Failure.invalidText) { try OrbitSourceArchive.read(invalid) }
}
