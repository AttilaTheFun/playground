import Foundation
import ShakerWorld
import Testing

@Test func shareTheAbilityAndInspectorNotThePilotOrProgress() throws {
    var flight = Flight()
    flight.apply(.init(property: .gravity, value: 4, planet: .frost))
    flight.apply(.init(property: .walkSpeed, value: 6))
    flight.step(.init(jump: true))
    let remix = FlightRemix(source: "// Kick → \nreturn 3 * airborne", state: flight)
    let url = try #require(remix.fragment())
    let restored = try #require(FlightRemix.read(url))
    #expect(restored == remix)
    #expect(restored.tuning.count == 2)
    #expect(restored.setup.contains("planet: .frost"))
    var initial = Flight()
    for change in restored.tuning { initial.apply(change) }
    #expect(initial.ground == .meadow)
    #expect(initial.value(for: .gravity, planet: .frost) == 4)
    #expect(initial.walkSpeed == 6 && initial.tick == 0)
    #expect(FlightRemix.read(url + "!") == nil)
    #expect(FlightRemix.read(String(url.dropLast(5))) == nil)
    #expect(FlightRemix.read("#orbit2." + url.dropFirst(8)) == nil)
    #expect(FlightRemix(source: String(repeating:"x", count: 8193), state: flight).fragment() == nil)
    var broken = remix
    broken.tuning.append(.init(property: .orbitRadius, value: 1.5, planet: .eclipse))
    #expect(broken.fragment() == nil)
    broken = remix
    broken.tuning.append(.init(property: .spin, value: 999))
    #expect(broken.fragment() == nil)
    broken.tuning = remix.tuning + remix.tuning
    #expect(broken.fragment() == nil)
}

@Test func exportedOrbitUsesOnlyTheSelectedSwiftTextAndReviewedPaths() throws {
    let remix = FlightRemix(source: "// Sundial", state: Flight())
    var files = ["Package.swift": "// tools", FlightRemix.path: "// old",
                 OrbitOpeningSettings.path: "// original settings\n"]
    let bytes = try #require(SourcePackage.archive(files, remix: remix))
    let text = String(decoding: bytes, as: UTF8.self)
    #expect(text.contains("// Sundial") && !text.contains("// old"))
    #expect(text.contains("// original settings\n"))
    #expect(bytes.prefix(4) == Data([80, 75, 3, 4]))
    #expect(bytes.suffix(22).prefix(4) == Data([80, 75, 5, 6]))
    files["../outside.swift"] = "no"
    #expect(SourcePackage.archive(files, remix: remix) == nil)
}

// Read the stored ZIP entries, rather than passing the pre-export catalog
// directly to the importer. The Mac opener sees files relative to Examples/.
private func download(_ catalog: [String: String], remix: FlightRemix) throws -> [String: Data] {
    let zip = try #require(SourcePackage.archive(catalog, remix: remix))
    func word(_ at: Int) -> Int { Int(zip[at]) + 256 * Int(zip[at + 1]) }
    var files = [String: Data]()
    var offset = 0
    for _ in catalog {
        try #require(offset + 30 <= zip.count)
        try #require(word(offset) == 0x4b50 && word(offset + 2) == 0x0403 && word(offset + 8) == 0)
        let length = word(offset + 18) + 65536 * word(offset + 20)
        let name = offset + 30
        let start = name + word(offset + 26)
        let end = start + length
        try #require(word(offset + 28) == 0 && end <= zip.count)
        let path = String(decoding: zip[name..<start], as: UTF8.self)
        try #require(path.hasPrefix("Examples/"))
        files[String(path.dropFirst("Examples/".count))] = zip.subdata(in: start..<end)
        offset = end
    }
    #expect(Set(files.keys) == Set(catalog.keys))
    return files
}

@MainActor @Test func inspectorSavesOnlyAppliedSettingsAsTheSameSwiftAsTheBrowserZIP() throws {
    let world = Expedition(clock: .init(.manual)) { SolarSystem() }
    let editor = FlightEditor()
    editor.synchronize(world.state)
    @MainActor func export() throws -> Data { try editor.openingSettings(for: world.state) }
    #expect(throws: FlightEditor.SettingsIssue.defaults) { try export() }

    editor.planet = .frost
    editor.begin(.orbitRadius)
    editor.adjust(.orbitRadius, value: 2.25)
    #expect(throws: FlightEditor.SettingsIssue.dragging) { try export() }
    editor.end()
    editor.adjust(.walkSpeed, value: 7)
    editor.synchronize(world.state)
    #expect(throws: FlightEditor.SettingsIssue.pending) { try export() }
    #expect(world.tick == 0)

    world.advance(FlightInput(tune: editor.action()))
    #expect(throws: FlightEditor.SettingsIssue.pending) { try export() }
    let traveler = try #require(editor.action())
    #expect(throws: FlightEditor.SettingsIssue.stale) { try export() }
    world.advance(FlightInput(tune: traveler))
    let bytes = try export()
    #expect(world.tick == 2 && editor.canUndo)
    let remix = FlightRemix(source: "// private Gravity.swift", state: world.state)
    let zip = try download(documentCatalog, remix: remix)
    #expect(bytes == zip[OrbitOpeningSettings.path])
    var original = documentCatalog
    let imported = try #require(OrbitOpeningSettings.read(from: [OrbitOpeningSettings.path: bytes], comparingTo: &original))
    #expect(imported.changes == [.init(property: .walkSpeed, value: 7),
                                 .init(property: .orbitRadius, value: 2.25, planet: .frost)])

    // A later Undo cannot change the document already in the system panel.
    editor.applyHistory(back: true)
    #expect(throws: FlightEditor.SettingsIssue.pending) { try export() }
    world.advance(FlightInput(tune: editor.action()))
    #expect(try export() != bytes)
    #expect(bytes == Data(remix.setup.utf8))
}

@MainActor @Test func downloadedSettingsBecomeReplayableInputsOnlyOnANewFlight() throws {
    let settings = OrbitOpeningSettings.path
    let catalog = ["Package.swift": "// tools", FlightRemix.path: "// original",
                   settings: "// original settings\n", "Orbit/Other.swift": "// original"]
    let plain = FlightRemix(source: "// original", state: Flight())
    let unchanged = try download(catalog, remix: plain)
    #expect(unchanged == catalog.mapValues { Data($0.utf8) })

    var flight = Flight()
    flight.apply(.init(property: .gravity, value: 4.25, planet: .frost))
    flight.apply(.init(property: .spin, value: -0.75, planet: .tide))
    flight.apply(.init(property: .walkSpeed, value: 7))
    let remix = FlightRemix(source: "// new jump", state: flight)
    var files = try download(catalog, remix: remix)
    files["Orbit/Other.swift"] = Data("// unrelated edit".utf8)
    var comparison = catalog
    let opening = try #require(OrbitOpeningSettings.read(from: files, comparingTo: &comparison))
    #expect(opening.changes == remix.tuning)
    #expect(comparison == catalog.merging([settings: remix.setup]) { _, new in new })
    let edits = files.keys.filter { files[$0] != comparison[$0].map { Data($0.utf8) } }.sorted()
    #expect(edits == [FlightRemix.path, "Orbit/Other.swift"])

    let world = World(clock: .init(.manual)) { SolarSystem() }
    var log = FlightLog()
    log.start(world, guided: false, trials: false, settings: opening.changes)
    #expect(world.tick == 3)
    #expect(world.recording.controls.compactMap(\.value.tune) == remix.tuning)
    #expect(world.state.planet(.tide).spin == -0.75)
    let editor = FlightEditor()
    editor.synchronize(world.state)
    editor.planet = .frost
    #expect(editor.read(.gravity) == 4.25 && editor.read(.walkSpeed) == 7)
    #expect(!editor.canUndo && editor.action() == nil)
    let state = world.state
    let take = try FlightArchive(world.recording).data()
    log.start(world, guided: true, trials: false, settings: opening.changes)
    #expect(world.tick == 0 && world.state == Flight())
    var restored = FlightLog(take: take, unlocked: false, location: "Meadow")
    try restored.resume(world)
    #expect(world.tick == 3 && world.state == state)
}

@Test func aHandEditedOpeningRemainsVisibleEvenWithAValidSettingsLine() throws {
    let key = OrbitOpeningSettings.path
    let catalog = [key: "// stock"]
    var flight = Flight()
    flight.apply(.init(property: .gravity, value: 4.25, planet: .frost))
    let setup = FlightRemix(source: "// stock", state: flight).setup
    let line = try #require(setup.split(separator: "\n").first { $0.contains(".init(") })
    for text in [
        setup + "// edit", setup + "func extra() {}", setup + "\u{0}",
        setup.replacingOccurrences(of: "4.25", with: "4.250"),
        setup.replacingOccurrences(of: "4.25", with: "41.0"),
        setup.replacingOccurrences(of: "4.25", with: "nan"),
        setup.replacingOccurrences(of: ".gravity", with: ".walkSpeed"),
        setup.replacingOccurrences(of: ".frost", with: ".unknown"),
        setup.replacingOccurrences(of: line, with: "\(line)\n\(line)"),
        String(repeating: " ", count: 4097) + setup,
    ] {
        var comparison = catalog
        let files = [key: Data(text.utf8), "Orbit/Other.swift": Data(setup.utf8)]
        #expect(OrbitOpeningSettings.read(from: files, comparingTo: &comparison) == nil)
        #expect(comparison == catalog)
    }
    var comparison = catalog
    let legacy = FlightRemix(source: "// stock", state: Flight()).setup
    let opening = try #require(OrbitOpeningSettings.read(from: [key: Data(legacy.utf8)], comparingTo: &comparison))
    #expect(opening.changes.isEmpty)
}

private let documentCatalog = [
    "Package.swift": "// tools\n",
    FlightRemix.path: "// stock\n",
    OrbitOpeningSettings.path: "// original settings\n",
    "Orbit/Café.swift": "// Café\n",
    "LICENSE": "license", "OrbitCredits.txt": "credits",
]

@Test func orbitDocumentOpensAnExistingLinkAndMatchesTheDownloadedSwiftBytes() throws {
    let link = "#orbit1.eyJzb3VyY2UiOiIvLyBLaWNrIiwidHVuaW5nIjpbeyJwbGFuZXQiOjEsInByb3BlcnR5IjoiZ3Jhdml0eSIsInZhbHVlIjo0LjI1fV19"
    let remix = try #require(FlightRemix.read(link))
    #expect(remix.fragment() == link)
    let expected = """
    // Recorded from the Orbit inspector. Each change becomes a replayable input.
    enum OpeningSettings {
        static let changes: [FlightTuning] = [
            .init(property: .gravity, value: 4.25, planet: .frost),
        ]
    }

    """
    let files = try OrbitDocument.sources(catalog: documentCatalog, remix: remix)
    #expect(files[FlightRemix.path] == "// Kick")
    #expect(files[OrbitOpeningSettings.path] == expected)
    let zip = try download(documentCatalog, remix: remix)
    #expect(files.mapValues { Data($0.utf8) } == zip.filter { $0.key.hasSuffix(".swift") })
    let restored = try OrbitDocument.remix(catalog: documentCatalog, sources: files)
    #expect(restored.fragment() == link)
}

@Test func originalAndLegacyEmptySettingsOpenAsTheSamePlainDocument() throws {
    let stock = try OrbitDocument.sources(catalog: documentCatalog, remix: nil)
    #expect(stock == documentCatalog.filter { $0.key.hasSuffix(".swift") })
    let plain = try OrbitDocument.remix(catalog: documentCatalog, sources: stock)
    #expect(plain.tuning.isEmpty)
    var old = stock
    old[OrbitOpeningSettings.path] = plain.setup
    #expect(old != stock)
    let restored = try OrbitDocument.remix(catalog: documentCatalog, sources: old)
    #expect(restored == plain)
    #expect(try OrbitDocument.sources(catalog: documentCatalog, remix: restored) == stock)
}

@Test func orbitDocumentRefusesUnsupportedPathsAndUnicodeEquivalentEdits() throws {
    let stock = try OrbitDocument.sources(catalog: documentCatalog, remix: nil)
    func refused(_ files: [String: String], mentioning path: String) {
        do {
            _ = try OrbitDocument.remix(catalog: documentCatalog, sources: files)
            Issue.record("Accepted an unrepresentable edit to \(path)")
        } catch {
            let reason = (error as? LocalizedError)?.errorDescription
            #expect(reason?.contains(path) == true)
        }
    }
    for path in stock.keys {
        var missing = stock
        missing.removeValue(forKey: path)
        refused(missing, mentioning: path)
    }
    for path in ["Package.swift", "Orbit/New.swift", "LICENSE", "../outside.swift"] {
        var files = stock
        files[path] = "// extra"
        refused(files, mentioning: path)
    }
    var equivalent = stock
    equivalent["Orbit/Café.swift"] = "// Cafe\u{301}\n"
    #expect(equivalent == stock)
    refused(equivalent, mentioning: "Café.swift")
    var renamed = stock
    renamed.removeValue(forKey: "Orbit/Café.swift")
    renamed["Orbit/Cafe\u{301}.swift"] = stock["Orbit/Café.swift"]
    #expect(renamed == stock)
    refused(renamed, mentioning: "Café.swift")
}

@Test func orbitDocumentChecksCanonicalSettingsAndTheEncodedLinkBudget() throws {
    let stock = try OrbitDocument.sources(catalog: documentCatalog, remix: nil)
    let a = FlightTuning(property: .gravity, value: 4.25, planet: .frost)
    let b = FlightTuning(property: .spin, value: -0.5, planet: .chime)
    var draft = stock
    draft[FlightRemix.path] = "func incomplete("
    draft[OrbitOpeningSettings.path] = FlightRemix(source: "// test", tuning: [a, b]).setup
    let remix = try OrbitDocument.remix(catalog: documentCatalog, sources: draft)
    #expect(remix.source == "func incomplete(" && remix.tuning == [a, b])
    let defaults = Flight()
    for planet in PlanetID.allCases {
        for key in FlightTuning.Property.allCases {
            #expect(key.initial(on: planet) == defaults.value(for: key, planet: planet))
        }
    }
    let invalid: [[FlightTuning]] = [
        [b, a], [a, a], [.init(property: .gravity, value: 12, planet: .frost)],
        [.init(property: .orbitRadius, value: 1, planet: .eclipse)],
        [.init(property: .toolPower, value: 21, planet: .frost)], [.init(property: .spin, value: .nan)],
    ]
    for tuning in invalid {
        draft[OrbitOpeningSettings.path] = FlightRemix(source: "// test", tuning: tuning).setup
        #expect(throws: (any Error).self) { try OrbitDocument.remix(catalog: documentCatalog, sources: draft) }
    }
    for source in ["", "\u{0}", String(repeating: "é", count: 4097), String(repeating: "\\", count: 8193)] {
        draft = stock
        draft[FlightRemix.path] = source
        #expect(throws: (any Error).self) { try OrbitDocument.remix(catalog: documentCatalog, sources: draft) }
        let bad = FlightRemix(source: source, tuning: [])
        #expect(throws: (any Error).self) { try OrbitDocument.sources(catalog: documentCatalog, remix: bad) }
    }
    for key in ["Package.swift", FlightRemix.path, OrbitOpeningSettings.path] {
        var incomplete = documentCatalog
        incomplete.removeValue(forKey: key)
        #expect(throws: (any Error).self) { try OrbitDocument.sources(catalog: incomplete, remix: nil) }
    }
}

@Test func remixKeepsTheLastFittingJSONLinkAndSwitchesOnTheNextByte() throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    var remix = FlightRemix(source: "", tuning: [])
    let room = (16_384 - "#orbit1.".utf8.count) / 4 * 3 - (try encoder.encode(remix)).count
    remix.source = String(repeating: "\\", count: room / 2) + String(repeating: "a", count: room % 2)
    let full = try #require(remix.fragment())
    let legacy = try encoder.encode(remix).base64EncodedString()
        .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
    #expect(full.utf8.count == 16_384)
    #expect(full == "#orbit1." + legacy)
    #expect(FlightRemix.read(full) == remix)
    remix.source.append("a")
    let compact = try #require(remix.fragment())
    #expect(compact.hasPrefix("#orbit2."))
    #expect(FlightRemix.read(compact) == remix)
}

@Test func fullSizeGravityAndEverySettingSurviveTheLinkAndSwiftZIP() throws {
    let comment = "// Cafe\u{301} 🪐 "
    let code = "\npublic func gravityV1(_ s: Float, _ g: Float, _ e: Float, _ a: Float) -> Float { return e * a }\n"
    let source = comment + String(repeating: "\\", count: 8192 - comment.utf8.count - code.utf8.count) + code
    let settings = FlightTuning.changes { key, planet in
        if key == .orbitRadius && planet == .eclipse { return nil }
        return key.range.upperBound.nextDown
    }
    let remix = FlightRemix(source: source, tuning: settings)
    let link = try #require(remix.fragment())
    #expect(link.hasPrefix("#orbit2.") && link.utf8.count <= 16_384)
    #expect(!link.contains("+") && !link.contains("/"))
    let restored = try #require(FlightRemix.read(link))
    #expect(restored.source.utf8.elementsEqual(source.utf8))
    #expect(restored.tuning == settings)
    let files = try OrbitDocument.sources(catalog: documentCatalog, remix: restored)
    let zip = try download(documentCatalog, remix: restored)
    #expect(zip[FlightRemix.path] == Data(source.utf8))
    #expect(zip[OrbitOpeningSettings.path] == Data(remix.setup.utf8))
    #expect(try OrbitDocument.remix(catalog: documentCatalog, sources: files).fragment() == link)
}

@Test func compactRemixRejectsAmbiguousOrDamagedPayloads() throws {
    func link(_ bytes: Data) -> String {
        "#orbit2." + bytes.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
    }
    let raw = Data(repeating: 92, count: 6300)
    let end = Data("\0[]".utf8)
    let valid = link(raw + end)
    #expect(FlightRemix.read(valid)?.source.utf8.elementsEqual(raw) == true)
    #expect(FlightRemix.read("#orbit1." + valid.dropFirst(8)) == nil)
    #expect(FlightRemix.read("#orbit3." + valid.dropFirst(8)) == nil)
    #expect(FlightRemix.read(String(valid.dropLast(4))) == nil)
    #expect(FlightRemix.read(valid + String(repeating: "A", count: 16_384)) == nil)
    let escaped = link(raw + Data("???".utf8) + end)
    #expect(escaped.contains("_") && FlightRemix.read(escaped) != nil)
    #expect(FlightRemix.read(escaped.replacingOccurrences(of: "_", with: "/")) == nil)
    for bytes in [end, raw, raw + Data([0xFF]) + end, raw + end + end, Data("x".utf8) + end,
                  Data(repeating: 92, count: 8193) + end] {
        #expect(FlightRemix.read(link(bytes)) == nil)
    }
    let entry = #"{"planet":1,"property":"gravity","value":4.25}"#
    for settings in ["[", "[] ", "[\(entry),\(entry)]", #"[{"planet":1,"property":"gravity","value":41}]"#,
                     #"[{"extra":0,"planet":1,"property":"gravity","value":4.25}]"#] {
        #expect(FlightRemix.read(link(raw + Data(("\0" + settings).utf8))) == nil)
    }
}

@Test func nativeOrbitReviewAcceptsOnlyTheTwoGeneratedManifestsAndRechecksSavedBytes() throws {
    let header = "// swift-tools-version: 6.2\nimport PackageDescription\n\nlet package = Package(\n    name: "
    let suffix = ",\n    targets: [.executableTarget(name: \"Orbit\")]\n)\n"
    var catalog = documentCatalog
    catalog["Package.swift"] = header + "\"Orbit\"" + suffix
    let remix = FlightRemix(source: "// Café\u{202E}\n", tuning: [
        .init(property: .walkSpeed, value: 6), .init(property: .gravity, value: 4, planet: .frost)
    ])
    var files = try OrbitDocument.sources(catalog: catalog, remix: remix).mapValues { Data($0.utf8) }
    func review() throws -> OrbitDocument.Review { try OrbitDocument.Review(catalog: catalog, sources: files) }
    let first = try review()
    #expect(first.gravity == Data(remix.source.utf8))
    #expect(first.settings == ["Traveler · walkSpeed · 6.0", "Frost · gravity · 4.0"])
    let link = try first.link(ifCurrent: review()).absoluteString
    #expect(link.hasPrefix(OrbitDocument.publishedAddress) && link.utf8.count == first.length)
    #expect(FlightRemix.read(String(link.dropFirst(OrbitDocument.publishedAddress.count))) == remix)

    files["Package.swift"] = Data((header + "\"Examples\"" + suffix).utf8)
    let downloaded = try review()
    #expect(try downloaded.link(ifCurrent: review()).absoluteString == link)
    #expect(throws: (any Error).self) { try first.link(ifCurrent: downloaded) }
    files[FlightRemix.path] = Data("// Cafe\u{301}\u{202E}\n".utf8)
    #expect(throws: (any Error).self) { try downloaded.link(ifCurrent: review()) }
    files[FlightRemix.path] = first.gravity
    files[OrbitOpeningSettings.path] = Data("// original settings\n".utf8)
    let defaults = try review()
    #expect(defaults.settings.isEmpty)
    #expect(throws: (any Error).self) { try downloaded.link(ifCurrent: defaults) }
    for path in ["Package.swift", "Orbit/Café.swift", "Orbit/Extra.swift", OrbitOpeningSettings.path] {
        let old = files[path]
        files[path, default: Data()].append(Data("// unsupported".utf8))
        #expect(throws: (any Error).self) { try review() }
        files[path] = old
    }
}
