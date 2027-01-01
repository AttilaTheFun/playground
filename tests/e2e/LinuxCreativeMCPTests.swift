import Foundation
import Testing

@Test func visualEditingAndDesktopMCP() throws {
    try LinuxDesktop.run { ui in
        let fixture = try ArtFixture(home: ui.home, studio: true)
        let image = fixture.image, folder = image.deletingLastPathComponent()
        let model = folder.appendingPathComponent("Torus.swift")
        let ring = folder.appendingPathComponent("Ring.swift")
        try Data("""
        import ShakerEditor

        @Editable public struct Torus {
            @Editable(value: 0.6, range: 0.3...1.4) public var radius: Double
            @Editable(value: 0.14, range: 0.03...0.25) public var tube: Double
            @Editable(value: false) public var visible: Bool
        }

        """.utf8).write(to: model)
        try Data("""
        import ShakerEditor

        #Editor("Ring") {
            Torus(radius: 0.72, visible: true)
        }

        @Editable struct Readout {
            @Editable(value: "Off") var caption: String
        }

        #Editor("Status") { Readout() }

        """.utf8).write(to: ring)
        let files = [image, fixture.bitmap, model, ring, fixture.root.appendingPathComponent("Package.swift"),
                     fixture.root.appendingPathComponent("Editor.swift")]
        let original = try Dictionary(uniqueKeysWithValues: files.map { ($0, try Data(contentsOf: $0)) })

        try DesktopMCPClient.expectDisabled(ui)
        let done = try ui.click(70, 112, on: "Settings", shows: "Done", 144...196, 97...128)
        let grant = try ui.click(121, 210, on: "MCP Setup", shows: "Allow Editing", 270...388, 349...382, action: true)
        let bridge = ui.home.path + "/.local/share/ShakerAgent/session"
        try ui.click(327, grant, on: "Allow Editing", expecting: "the explicit editing grant") {
            FileManager.default.fileExists(atPath: bridge)
        }
        let client = try DesktopMCPClient(ui)
        defer { client.close() }
        try client.initialize()
        try client.expectIdle()
        _ = try ui.click(165, done, on: "Done", shows: "MCP On · Disconnect", 80...230, 140...174, action: true)
        try ui.open(fixture.root)
        try client.expectIdle()

        // Every transition must agree on disk, in the actual UI, and over
        // stdio. Returning to identical bytes still requires a new revision.
        var revisions = Set<String>()
        @discardableResult
        func check<Value: Equatable>(_ path: URL, _ text: String, _ preview: () throws -> Value,
                                     _ expected: Value) throws -> String {
            try ui.wait("\(path.lastPathComponent) on disk and screen") {
                try path.text() == text && preview() == expected
            }
            let state = try client.inspect()
            try #require(state.source == text)
            try #require(state.file == path.lastPathComponent)
            let fresh = revisions.insert(state.revision).inserted
            try #require(!state.revision.isEmpty && fresh)
            try client.checkTools()
            return state.revision
        }

        func undo(_ file: URL, to source: String) throws {
            try ui.click(1022, 152, on: "Undo", expecting: "\(file.lastPathComponent) restored") {
                try file.text() == source
            }
        }
        func invert(to source: String) throws {
            let row = try ui.label("Add Effect", 1037...1058, 746...797, action: true)
            let y = try ui.click(1067, row, on: "Add Effect", shows: "Invert", 475...555, 493...524)
            try ui.click(520, y, on: "Invert", expecting: "the saved image effect") {
                try image.text() == source
            }
        }

        let cover = try ui.label("Cover", 332...390, 412...445)
        try ui.click(360, cover, on: "Cover", expecting: "the four-color preview") {
            try ui.quadrants() == [4, 2, 1, 6]
        }
        let saved = try image.text()
        let beginning = try check(image, saved, ui.quadrants, [4, 2, 1, 6])
        let inverted = saved.replacingOccurrences(of: ".contrast(1.03),", with: ".contrast(1.03),\n            .invert,")
        try invert(to: inverted)
        let colorEdit = try check(image, inverted, ui.quadrants, [3, 5, 6, 1])
        try client.replace(beginning, with: saved, accepted: false)
        let mirrored = inverted.replacingOccurrences(of: ".invert", with: ".mirror")
        try client.replace(colorEdit, with: mirrored)
        let remoteEdit = try check(image, mirrored, ui.quadrants, [2, 4, 6, 1])
        let both = mirrored.replacingOccurrences(of: ".mirror,", with: ".mirror,\n            .invert,")
        try invert(to: both)
        try check(image, both, ui.quadrants, [5, 3, 1, 6])
        try undo(image, to: mirrored)
        try check(image, mirrored, ui.quadrants, [2, 4, 6, 1])
        try client.replace(remoteEdit, with: both, accepted: false)
        try undo(image, to: inverted)
        try check(image, inverted, ui.quadrants, [3, 5, 6, 1])
        try undo(image, to: saved)
        let lastImage = try check(image, saved, ui.quadrants, [4, 2, 1, 6])
        try #require(try Data(contentsOf: fixture.bitmap) == original[fixture.bitmap])

        print("Image pixels match visual edits, MCP edits, stale revision rejection and three undos.")

        func silhouette() throws -> [Bool] {
            try [140, 265, 365].map { try ui.pixel($0, 540).red > 145 }
        }
        let medium = [false, true, true], large = [true, false, false], small = [false, false, true]
        try ui.backToProject()
        try client.expectIdle()
        let entry = try ui.label("Ring", 332...390, 472...509)
        try ui.click(350, entry, on: "Ring", expecting: "the 3D ring") { try silhouette() == medium }
        let shape = try ring.text()
        let ringStart = try check(ring, shape, silhouette, medium)
        // The UI can see Torus.swift. Only the second site and its model
        // live together in the one file the desktop client may inspect.
        let fields = try client.editors()
        try #require(fields.file == "Ring.swift" && fields.revision == ringStart)
        try #require(fields.editors.map(\.model) == ["Readout"])
        let site = try #require(fields.editors.first)
        try #require(site.fields.map(\.name) == ["caption"])
        try #require(site.fields.first?.value == "Off" && site.fields.first?.overridden == false)
        func pendingReview() throws -> Bool {
            let settings = ui.home.appendingPathComponent(".config/shaker_linux_application_bin.plist")
            let data = try Data(contentsOf: settings)
            let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
            let pending = plist?["dev.isomer.shaker.mcp.pendingReview.v1"] as? [String] ?? []
            return pending.contains(ring.path)
        }
        try client.set(ringStart, site: site.id, field: "caption", value: "Off")
        try #require(try !pendingReview())
        try client.set(ringStart, site: site.id, field: "caption", value: "Très clair")
        let lit = shape.replacingOccurrences(of: "Readout()", with: "Readout(caption: \"Très clair\")")
        try check(ring, lit, silhouette, medium)
        try #require(try pendingReview())
        try client.set(ringStart, site: site.id, field: "caption", value: "Stale", accepted: false)
        try undo(ring, to: shape)
        try check(ring, shape, silhouette, medium)
        try #require(try pendingReview())
        print("A same-file MCP field edit autosaved, required preview review and undid in one step.")
        try client.replace(lastImage, with: mirrored, accepted: false)
        try ui.click(1064, 320, on: "Radius", expecting: "the larger ring") { try silhouette() == large }
        let expanded = try client.inspect().source
        try #require(expanded.replacing(/1\.0\d+/, with: "0.72") == shape && expanded != shape)
        let radiusEdit = try check(ring, expanded, silhouette, large)
        let contracted = shape.replacingOccurrences(of: "0.72", with: "0.4")
        try client.replace(radiusEdit, with: contracted)
        try check(ring, contracted, silhouette, small)
        // The range narrows around the smaller radius.
        try ui.click(1092, 320, on: "Radius", expecting: "the medium ring") { try silhouette() == medium }
        let resized = try client.inspect().source
        try #require(resized.replacing(/0\.7\d+/, with: "0.72") == shape)
        try check(ring, resized, silhouette, medium)
        for (text, size) in [(contracted, small), (expanded, large), (shape, medium)] {
            try undo(ring, to: text)
            try check(ring, text, silhouette, size)
        }

        print("Studio, MCP and disk agree on the active declaration and rendered geometry.")

        try ui.backToProject()
        try client.expectIdle()
        let inspector = try ui.click(839, 498, on: "Open With", shows: "Inspector", 475...580, 455...485)
        func enabled() throws -> Bool {
            let pixel = try ui.pixel(1068, 581)
            return pixel.green - pixel.red > 70
        }
        try ui.click(520, inspector, on: "Inspector", expecting: "Visible switched on") { try enabled() }
        try check(ring, shape, enabled, true)
        try ui.click(1090, 581, on: "Visible", expecting: "the switch off") { try !enabled() }
        let hidden = shape.replacingOccurrences(of: "visible: true", with: "visible: false")
        let visibilityEdit = try check(ring, hidden, enabled, false)
        try client.replace(visibilityEdit, with: contracted)
        try check(ring, contracted, enabled, true)
        try ui.click(1090, 581, on: "Visible", expecting: "the switch off") { try !enabled() }
        try check(ring, contracted.replacingOccurrences(of: "visible: true", with: "visible: false"), enabled, false)
        try undo(ring, to: contracted)
        try check(ring, contracted, enabled, true)
        try undo(ring, to: hidden)
        try check(ring, hidden, enabled, false)
        try undo(ring, to: shape)
        let lastRing = try check(ring, shape, enabled, true)

        // Editing a default moves the active file to the shared model
        // while keeping the Inspector open.
        try ui.click(860, 241, on: "Defaults", expecting: "the inherited default") { try !enabled() }
        try ui.click(1090, 581, on: "Visible", expecting: "the switch on") { try enabled() }
        let defaults = String(decoding: try #require(original[model]), as: UTF8.self)
        let inherited = defaults.replacingOccurrences(of: "value: false", with: "value: true")
        let defaultEdit = try check(model, inherited, enabled, true)
        try client.replace(lastRing, with: hidden, accepted: false)
        try client.replace(defaultEdit, with: defaults)
        try check(model, defaults, enabled, false)
        try undo(model, to: inherited)
        try check(model, inherited, enabled, true)
        try undo(model, to: defaults)
        let pending = try check(model, defaults, enabled, false)
        try client.verifyDisconnect(ui, revision: pending, source: inherited) {
            try ui.backToProject()
            let disconnect = try ui.click(343, 144, on: "Close", shows: "MCP On · Disconnect",
                                          80...230, 140...174, action: true)
            try ui.click(175, disconnect, on: "Disconnect MCP", expecting: "editing grant revocation") {
                !FileManager.default.fileExists(atPath: bridge)
            }
        }
        print("Inspector edits, shared defaults and revocation with a pending edit passed.")
        for (file, bytes) in original {
            #expect(try Data(contentsOf: file) == bytes, "Changed \(file.lastPathComponent)")
        }
    }
}
