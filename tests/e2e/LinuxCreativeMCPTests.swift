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
        ui.click(70, 112) // Settings
        ui.click(121, 210)
        ui.click(327, 366) // Allow Editing
        let bridge = ui.home.path + "/.local/share/ShakerAgent/session"
        try ui.wait("the explicit editing grant") { FileManager.default.fileExists(atPath: bridge) }
        let client = try DesktopMCPClient(ui)
        defer { client.close() }
        try client.initialize()
        try client.expectIdle()
        ui.click(165, 112)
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

        func undo() { ui.click(1022, 152) }
        func invert() {
            ui.click(1067, 746) // Add Effect
            ui.click(520, 490) // Invert
        }

        ui.click(360, try ui.label("Cover", 332...390, 412...445))
        let saved = try image.text()
        let beginning = try check(image, saved, ui.quadrants, [4, 2, 1, 6])
        let inverted = saved.replacingOccurrences(of: ".contrast(1.03),", with: ".contrast(1.03),\n            .invert,")
        invert()
        let colorEdit = try check(image, inverted, ui.quadrants, [3, 5, 6, 1])
        try client.replace(beginning, with: saved, accepted: false)
        let mirrored = inverted.replacingOccurrences(of: ".invert", with: ".mirror")
        try client.replace(colorEdit, with: mirrored)
        let remoteEdit = try check(image, mirrored, ui.quadrants, [2, 4, 6, 1])
        invert()
        let both = mirrored.replacingOccurrences(of: ".mirror,", with: ".mirror,\n            .invert,")
        try check(image, both, ui.quadrants, [5, 3, 1, 6])
        undo()
        try check(image, mirrored, ui.quadrants, [2, 4, 6, 1])
        try client.replace(remoteEdit, with: both, accepted: false)
        undo()
        try check(image, inverted, ui.quadrants, [3, 5, 6, 1])
        undo()
        let lastImage = try check(image, saved, ui.quadrants, [4, 2, 1, 6])
        try #require(try Data(contentsOf: fixture.bitmap) == original[fixture.bitmap])

        print("Image pixels match visual edits, MCP edits, stale revision rejection and three undos.")

        func silhouette() throws -> [Bool] {
            try [140, 265, 365].map { try ui.pixel($0, 540).red > 145 }
        }
        let medium = [false, true, true], large = [true, false, false], small = [false, false, true]
        ui.click(90, 109) // Back to Project
        try client.expectIdle()
        ui.click(350, try ui.label("Ring", 332...390, 472...509))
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
        undo()
        try check(ring, shape, silhouette, medium)
        try #require(try pendingReview())
        print("A same-file MCP field edit autosaved, required preview review and undid in one step.")
        try client.replace(lastImage, with: mirrored, accepted: false)
        ui.click(1064, 320) // Increase radius
        try ui.wait("the larger ring") { try silhouette() == large }
        let expanded = try client.inspect().source
        try #require(expanded.replacing(/1\.0\d+/, with: "0.72") == shape && expanded != shape)
        let radiusEdit = try check(ring, expanded, silhouette, large)
        let contracted = shape.replacingOccurrences(of: "0.72", with: "0.4")
        try client.replace(radiusEdit, with: contracted)
        try check(ring, contracted, silhouette, small)
        ui.click(1092, 320) // The range narrows around the smaller radius
        try ui.wait("the medium ring") { try silhouette() == medium }
        let resized = try client.inspect().source
        try #require(resized.replacing(/0\.7\d+/, with: "0.72") == shape)
        try check(ring, resized, silhouette, medium)
        for (text, size) in [(contracted, small), (expanded, large), (shape, medium)] {
            undo()
            try check(ring, text, silhouette, size)
        }

        print("Studio, MCP and disk agree on the active declaration and rendered geometry.")

        ui.click(90, 109)
        try client.expectIdle()
        ui.click(839, 498) // Open With
        ui.click(520, 470) // Inspector
        func enabled() throws -> Bool {
            let pixel = try ui.pixel(1068, 581)
            return pixel.green - pixel.red > 70
        }
        try check(ring, shape, enabled, true)
        ui.click(1090, 581)
        let hidden = shape.replacingOccurrences(of: "visible: true", with: "visible: false")
        let visibilityEdit = try check(ring, hidden, enabled, false)
        try client.replace(visibilityEdit, with: contracted)
        try check(ring, contracted, enabled, true)
        ui.click(1090, 581)
        try check(ring, contracted.replacingOccurrences(of: "visible: true", with: "visible: false"), enabled, false)
        undo()
        try check(ring, contracted, enabled, true)
        undo()
        try check(ring, hidden, enabled, false)
        undo()
        let lastRing = try check(ring, shape, enabled, true)

        // Editing a default moves the active file to the shared model
        // while keeping the Inspector open.
        ui.click(860, 241)
        try ui.wait("the inherited default") { try !enabled() }
        ui.click(1090, 581)
        let defaults = String(decoding: try #require(original[model]), as: UTF8.self)
        let inherited = defaults.replacingOccurrences(of: "value: false", with: "value: true")
        let defaultEdit = try check(model, inherited, enabled, true)
        try client.replace(lastRing, with: hidden, accepted: false)
        try client.replace(defaultEdit, with: defaults)
        try check(model, defaults, enabled, false)
        undo()
        try check(model, inherited, enabled, true)
        undo()
        let pending = try check(model, defaults, enabled, false)
        try client.verifyDisconnect(ui, revision: pending, source: inherited) {
            ui.click(90, 109)
            ui.click(343, 144)
            ui.click(175, 155) // Disconnect MCP
            try ui.wait("editing grant revocation") { !FileManager.default.fileExists(atPath: bridge) }
        }
        print("Inspector edits, shared defaults and revocation with a pending edit passed.")
        for (file, bytes) in original {
            #expect(try Data(contentsOf: file) == bytes, "Changed \(file.lastPathComponent)")
        }
    }
}
