import Foundation
import Testing

/// Exercise the actual developer package, without either binary, dependencies,
/// a manifest evaluator or a compiler. The declaration and model are separate.
@MainActor @Test func guestEditorsUseSeparateGrantsAgainstOneCheckedSourceZIP() async throws {
    let fixture = URL(fileURLWithPath: "tests/editor_wasm/PixelBadge", isDirectory: true)
    let files = ["Package.swift", "Editor.swift", "Sources/PixelBadge/Badge.swift",
                 "Sources/PixelBadge/Site.swift", "Tests/PixelBadgeTests/BadgeTests.swift"]
    let zip = try ProjectExport.zip(Dictionary(uniqueKeysWithValues: files.map {
        ($0, try Data(contentsOf: fixture.appendingPathComponent($0)))
    }))
    try await withFolder { root, sources in
        let folder = try await BrowserPackage(zip).copy(in: root, sources: sources)
        #expect(await folder.select(folder.selected))
        await folder.loadContent()
        let content = try #require(folder.content)
        let site = try #require(content.entries.first { $0.name == "Heartbeat" })
        let entries = content.guestEditors(for: site.id)
        #expect(entries.map(\.registration.name) == ["Tile Studio", "Badge Caption"])
        #expect(entries.map(\.registration.symbol) == ["square.grid.2x2", "text.bubble"])
        #expect(entries.allSatisfy { $0.artifactPath == nil })
        let tile = try #require(entries.first)
        let caption = try #require(entries.last)
        #expect(tile.id != caption.id)
        @MainActor func proposal(_ entry: GuestEditorCatalog.Entry, field: String, value: String)
            throws -> (WasmEditorSession, Data) {
            struct Input: Decodable { let generation: String; let fields: [String: String] }
            let grant = try WasmEditorSession(index: content.index, siteID: site.id, registration: entry.registration,
                                              fields: [field])
            let snapshot = try JSONDecoder().decode(Input.self, from: grant.snapshot())
            #expect(Array(snapshot.fields.keys) == [field])
            let reply = try JSONEncoder().encode(["generation": snapshot.generation, "field": field, "value": value])
            #expect(try grant.proposal(reply).field == field)
            return (grant, reply)
        }
        await folder.inspect(site, guestID: tile.id)
        #expect(folder.guestEditor == tile)
        let original = try #require(folder.text)
        let firstOpening = folder.guestOpening
        let originalRevision = folder.revision
        let (paint, color) = try proposal(tile, field: "tiles", value: "CC.C./CGCCC/CCCCC/.CCC./..C..")
        let (write, line) = try proposal(caption, field: "caption", value: "Cre\u{301}er 🌈")
        await #expect(throws: EditableSource.Failure.stale) {
            try await folder.applyGuest(write, reply: line, opening: firstOpening, originalRevision: originalRevision)
        }
        try await folder.applyGuest(paint, reply: color, opening: firstOpening, originalRevision: originalRevision)
        #expect(folder.text == original.replacingOccurrences(of: ".C.C./", with: "CC.C./"))
        await folder.undoContent()
        #expect(try await BrowserPackage.archive(folder) == zip)
        let (again, next) = try proposal(tile, field: "tiles", value: "CC.C./CGCCC/CCCCC/.CCC./..C..")
        await #expect(throws: EditableSource.Failure.stale) {
            try await folder.applyGuest(again, reply: next, opening: firstOpening, originalRevision: originalRevision)
        }
        await folder.inspect(site, guestID: caption.id)
        let previous = folder.guestOpening
        await folder.inspect(site, guestID: tile.id)
        await folder.inspect(site, guestID: caption.id)
        await #expect(throws: EditableSource.Failure.stale) {
            try await folder.applyGuest(write, reply: line, opening: previous, originalRevision: folder.revision)
        }
        try await folder.applyGuest(write, reply: line, opening: folder.guestOpening, originalRevision: folder.revision)
        #expect(folder.text == original.replacingOccurrences(of: "Made by hand", with: "Cre\u{301}er 🌈"))
        await folder.undoContent()
        #expect(try await BrowserPackage.archive(folder) == zip)
        for path in ["Editor.swift", "Sources/PixelBadge/Badge.swift", "Package.swift"] {
            let slot = try #require(folder.paths.firstIndex(of: path))
            let source = try await sources.read(folder.id, slot)
            let (peer, value) = try proposal(caption, field: "caption", value: "No write")
            #expect(try await sources.replace(folder.id, slot, source, "// changed in another tab"))
            await #expect(throws: EditableSource.Failure.stale) {
                try await folder.applyGuest(peer, reply: value, opening: folder.guestOpening, originalRevision: folder.revision)
            }
            #expect(try await sources.read(folder.id, folder.selected) == original)
            #expect(try await sources.replace(folder.id, slot, "// changed in another tab", source))
        }
    }
}
