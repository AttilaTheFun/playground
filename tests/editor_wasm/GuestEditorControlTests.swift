import Foundation
import ShakerWorkspace
import Testing

@Test func expiredGrantInterruptsRunningGuestInitialization() async throws {
    // Tiny module exporting memory and an _initialize that stays in a loop.
    let module = Data([
        0, 97, 115, 109, 1, 0, 0, 0,
        1, 4, 1, 96, 0, 0,
        3, 2, 1, 0,
        5, 3, 1, 0, 1,
        7, 24, 2, 6, 109, 101, 109, 111, 114, 121, 2, 0,
        11, 95, 105, 110, 105, 116, 105, 97, 108, 105, 122, 101, 0, 0,
        10, 9, 1, 7, 0, 3, 64, 12, 0, 11, 11,
    ])
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wasm")
    try module.write(to: url, options: .withoutOverwriting)
    defer { try? FileManager.default.removeItem(at: url) }
    let artifact = try GuestEditorArtifact(selected: url)
    let start = ContinuousClock.now
    let runtime = GuestEditorRuntime(deadline: start + .milliseconds(20))
    await #expect(throws: WasmEditorSession.Failure.expired) {
        try await runtime.start(artifact, snapshot: Data())
    }
    #expect(start.duration(to: .now) < .seconds(2))
}

/// Isomer tree.proto wire fixtures, independent of any compiled guest binary.
private func varint(_ value: Int) -> [UInt8] {
    var n = value
    var bytes: [UInt8] = []
    while n >= 128 {
        bytes.append(UInt8(n & 127) | 128)
        n >>= 7
    }
    bytes.append(UInt8(n))
    return bytes
}

private func bytes(_ field: Int, _ payload: [UInt8]) -> [UInt8] {
    varint(field << 3 | 2) + varint(payload.count) + payload
}

private func patch(_ node: [UInt8]) -> [UInt8] {
    bytes(1, bytes(1, [110]) + bytes(2, node))
}

private let textNode = [UInt8(8), 1] + bytes(2, Array("Adjust".utf8))
private let button = bytes(39, Array("n.tap".utf8)) + bytes(45, textNode)

@Test func renderOnlyTheSupportedNativePanel() throws {
    let slider = [UInt8(8), 9, 25, 0, 0, 0, 0, 0, 0, 224, 63] + bytes(21, Array("n.slider".utf8))
    let stack = [UInt8(8), 3] + bytes(45, textNode) + bytes(45, button) + bytes(45, slider)
    let panel = try GuestEditorControl.panel(patch(stack))
    #expect(panel == [.label("Adjust"), .button(id: "n.tap", title: "Adjust"), .slider(id: "n.slider", fraction: 0.5)])
}

@Test func rejectUnsafeDuplicatedOrMalformedControls() {
    let unsupported = [
        bytes(45, button) + bytes(45, button),
        bytes(45, [8, 11]) + bytes(45, button),
        bytes(45, [8, 7] + bytes(16, Array("remote".utf8))) + bytes(45, button),
        bytes(39, []) + bytes(45, textNode),
        bytes(39, [1]) + bytes(45, button),
        bytes(45, [8, 9, 25, 0, 0, 0, 0, 0, 0, 248, 127] + bytes(21, [1])),
    ]
    for node in unsupported {
        #expect(throws: (any Error).self) { try GuestEditorControl.panel(patch(node)) }
    }
    for malformed in [[], [10, 255], [10, 127], [10, 1, 5], Array(repeating: UInt8(0), count: 65_537)] {
        #expect(throws: (any Error).self) { try GuestEditorControl.panel(malformed) }
    }
}

@Test func rejectDeepAndWideInputBeforeRecursiveDecoding() {
    var deep = button
    for _ in 0..<500 { deep = bytes(45, deep) }
    let wide = Array(repeating: bytes(45, textNode), count: 128).flatMap { $0 } + bytes(45, button)
    for node in [deep, wide] {
        #expect(throws: GuestEditorFault.self) { try GuestEditorControl.panel(patch(node)) }
    }
}

@Test func inactiveGuestNeverAcceptsAnEvent() async {
    let runtime = GuestEditorRuntime()
    await #expect(throws: GuestEditorFault.self) {
        try await runtime.activate(.button(id: "invented", title: "Forged"))
    }
}

private func rectangle(red: Float = 1, alpha: Float = 1, extra: [UInt8] = []) -> [UInt8] {
    func component(_ tag: UInt8, _ value: Float) -> [UInt8] {
        [tag] + withUnsafeBytes(of: value.bitPattern.littleEndian, Array.init)
    }
    let color = component(13, red) + component(37, alpha)
    return [8, 2, 72, 0] + bytes(10, color) + extra
}

private func swatch(_ id: String, _ title: String = "Coral", shape: [UInt8] = rectangle()) -> [UInt8] {
    let label = bytes(1, Array("a11yLabel".utf8)) + bytes(2, Array(title.utf8))
    return bytes(39, Array(id.utf8)) + bytes(24, label) + bytes(45, bytes(45, shape))
}

private func grid(_ rows: [[[UInt8]]]) -> [UInt8] {
    let stacks = rows.flatMap { row in
        bytes(45, [8, 3, 104, 0] + row.flatMap { bytes(45, $0) })
    }
    return patch([8, 3, 104, 1] + stacks)
}

@Test func swatchesPreserveColorLayoutAndAccessibleActions() throws {
    let first = swatch("a", "Row 1, column 1, red")
    let rows = [[first, swatch("b")], [swatch("c"), swatch("d")]]
    let controls = try GuestEditorControl.panel(grid(rows))
    guard controls.count == 1, case .swatches(let panel) = controls[0] else {
        Issue.record("Expected one grid")
        return
    }
    #expect(panel.map { $0.map(\.id) } == [["a", "b"], ["c", "d"]])
    let cell = panel[0][0]
    #expect(cell.red == 1 && cell.green == 0 && cell.blue == 0)
    #expect(cell.label == "Row 1, column 1, red")
    #expect(controls[0].allows(cell.action))
    #expect(!controls[0].allows(.button(id: cell.id, title: "Unrelated")))
    #expect(!controls[0].allows(.button(id: "other", title: cell.label)))
    #expect(!controls[0].allows(.slider(id: cell.id, fraction: 0.5)))
    #expect(!controls[0].allows(controls[0]))
}

@Test func rejectInaccessibleOrUnboundedSwatchGrids() {
    let first = swatch("a")
    let invalid = [
        swatch("b", " "),
        swatch("b", "One\nTwo"),
        swatch("b", String(repeating: "x", count: 129)),
        swatch("b", shape: rectangle(red: .nan)),
        swatch("b", shape: rectangle(red: -.infinity)),
        swatch("b", shape: rectangle(red: 1.1)),
        swatch("b", shape: rectangle(alpha: 0.5)),
        swatch("b", shape: rectangle(extra: bytes(39, [1]))),
        swatch("b", shape: rectangle(extra: bytes(45, button))),
        swatch("b", shape: rectangle(extra: bytes(16, [1]))),
        first,
    ]
    for cell in invalid {
        #expect(throws: GuestEditorFault.self) { try GuestEditorControl.panel(grid([[first, cell]])) }
    }
    let tooWide = (0..<7).map { swatch("wide\($0)") }
    let tooHigh = (0..<9).map { [swatch("tall\($0)")] }
    let tooMany = (0..<6).map { row in (0..<6).map { swatch("tile\(row)_\($0)") } }
    for bad in [[tooWide], tooHigh, tooMany, [[first], [swatch("b"), swatch("c")]]] {
        #expect(throws: GuestEditorFault.self) { try GuestEditorControl.panel(grid(bad)) }
    }
}

private func string(_ field: Int, _ value: String) -> [UInt8] {
    bytes(field, Array(value.utf8))
}

private func parameter(_ name: String, _ value: String) -> [UInt8] {
    bytes(24, string(1, name) + string(2, value))
}

private func field(_ label: String = "Caption", value: String = "Hello") -> [UInt8] {
    [8, 8] + string(2, value) + string(20, label) + string(21, "n.text")
}

private func switchRow(_ control: [UInt8]) -> [UInt8] {
    [8, 3, 104, 0] + bytes(45, textNode) + bytes(45, [8, 4]) + bytes(45, control)
}

private func switchNode(_ value: String = "1") -> [UInt8] {
    [8, 11] + string(2, value) + string(21, "n.host") + string(22, "toggle")
}

@Test func oneTextEventSendsExactlyTheCompletedUTF8Value() throws {
    let text = "Cafe\u{301} · 東京 👩🏽‍🎨"
    let node = field() + parameter("a11yLabel", "Badge caption")
    let panel = try GuestEditorControl.panel(patch(node))
    #expect(panel == [.textField(id: "n.text", title: "Badge caption", value: "Hello")])
    let event = try panel[0].event(fraction: nil, text: text)
    #expect(event.id == "n.text" && event.value.utf8.elementsEqual(text.utf8))
    #expect(try panel[0].event(fraction: nil, text: "").value == "")
    #expect(!panel[0].allows(.textField(id: "n.text", title: "Unrelated", value: "Hello")))
    #expect(!panel[0].allows(.button(id: "n.text", title: "Badge caption")))
    for invalid in [nil, "Hello", "a\nb", "x\u{202E}y", String(repeating: "🎨", count: 1_025)] {
        #expect(throws: GuestEditorFault.self) { try panel[0].event(fraction: nil, text: invalid) }
    }
    #expect(throws: GuestEditorFault.self) { try panel[0].event(fraction: 0, text: text) }
}

@Test func rejectMultilineSecureAnonymousOrNestedTextAndForeignActions() {
    let invalid = [
        field(""), field("  "), field(value: String(repeating: "é", count: 2049)),
        field() + bytes(45, textNode), field() + string(39, "tap"),
        field() + parameter("secure", "1"), field() + parameter("axis", "v"),
        field() + parameter("submit", "other"), field() + parameter("keys", "key"),
        field() + parameter("editor", "1"), field() + parameter("focusId", "focus"),
        field() + parameter("a11yLabel", "x") + parameter("a11yLabel", "y"),
        string(39, "tap") + bytes(45, field()),
        bytes(45, field()) + bytes(45, field()),
    ]
    for node in invalid {
        #expect(throws: GuestEditorFault.self) { try GuestEditorControl.panel(patch(node)) }
    }
}

@Test func projectOnlyTheStandardLabeledBooleanSwitch() throws {
    for value in ["0", "1"] {
        let panel = try GuestEditorControl.panel(patch(switchRow(switchNode(value))))
        #expect(panel == [.toggle(id: "n.host", title: "Adjust", isOn: value == "1")])
        #expect(try panel[0].event(fraction: nil, text: nil).value == (value == "1" ? "0" : "1"))
        #expect(throws: GuestEditorFault.self) { try panel[0].event(fraction: nil, text: "1") }
    }
    let invalid = [
        switchNode(), switchRow(switchNode("true")), switchRow(switchNode() + parameter("disabled", "1")),
        switchRow(switchNode() + string(23, "option")), switchRow(switchNode() + bytes(45, textNode)),
        switchRow(switchNode() + string(39, "tap")), switchRow(switchNode() + string(22, "menu")),
    ]
    for node in invalid {
        #expect(throws: GuestEditorFault.self) { try GuestEditorControl.panel(patch(node)) }
    }
}

@Test func layoutGroupsAdjacentButtonsWithoutChangingTheOrderOfOtherControls() {
    let controls: [GuestEditorControl] = [
        .label("Palette"),
        .button(id: "a", title: "Rotate"), .button(id: "b", title: "Flip"),
        .slider(id: "level", fraction: 0.5), .button(id: "c", title: "Reset"),
        .toggle(id: "switch", title: "Show", isOn: true),
        .button(id: "d", title: "Add"), .button(id: "e", title: "Remove"),
    ]
    let rows = GuestEditorControl.layout(controls)
    #expect(rows == [0..<1, 1..<3, 3..<4, 4..<5, 5..<6, 6..<8])
    #expect(rows.flatMap { controls[$0] } == controls)
    #expect(GuestEditorControl.layout([]).isEmpty)
}
