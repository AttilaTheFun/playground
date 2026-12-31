import Foundation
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
    broken.tuning.append(.init(property: .spin, value: 999))
    #expect(broken.fragment() == nil)
    broken.tuning = remix.tuning + remix.tuning
    #expect(broken.fragment() == nil)
}

@Test func exportedOrbitUsesOnlyTheSelectedSwiftTextAndReviewedPaths() throws {
    let remix = FlightRemix(source: "// Sundial", state: Flight())
    var files = ["Package.swift": "// tools", FlightRemix.path: "// old",
                 "Orbit/Abilities/OpeningSettings.swift": "// old"]
    let bytes = try #require(SourcePackage.archive(files, remix: remix))
    let text = String(decoding: bytes, as: UTF8.self)
    #expect(text.contains("// Sundial") && !text.contains("// old"))
    #expect(bytes.prefix(4) == Data([80, 75, 3, 4]))
    #expect(bytes.suffix(22).prefix(4) == Data([80, 75, 5, 6]))
    files["../outside.swift"] = "no"
    #expect(SourcePackage.archive(files, remix: remix) == nil)
}
