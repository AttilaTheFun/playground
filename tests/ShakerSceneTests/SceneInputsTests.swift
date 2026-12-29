import ShakerScene
import Testing

private func study(_ inputs: SceneInputs) -> Scene {
    @Editable("height", "Height", 0.1...1, in: inputs) var height: Float = 0.4
    @Editable("count", "Count", 1...8, unit: "", step: 1, in: inputs) var count: Float = 2
    return Scene("Vessels") {
        for i in 0..<Int(count) { Vase(height: height).identified("vase-\(i)") }
    }
}

@Test func editableSceneInputsAreLocalAndSerializable() throws {
    let one = try SceneInputs.evaluate(study, values: ["height": 0.7, "count": 3])
    let two = try SceneInputs.evaluate(study)
    #expect(one.inputs?.map(\.value) == [0.7, 3])
    #expect(one.roots.count == 3)
    if case .vase(let vase) = one.roots[0].geometry {
        #expect(vase.height == 0.7)
    } else {
        Issue.record("Expected a vase")
    }
    #expect(two.inputs?.map(\.value) == [0.4, 2])
    #expect(two.roots.count == 2)
    try one.validate()
    for invalid: [String: Float] in [["count": 1.5], ["count": 0], ["height": .nan], ["other": 1]] {
        #expect(throws: SceneError.self) { try SceneInputs.evaluate(study, values: invalid) }
    }
}

@Test func duplicateInputsFail() {
    #expect(throws: SceneError.invalidField("same")) {
        try SceneInputs.evaluate { inputs in
            @Editable("same", "Width", 0...1, in: inputs) var width: Float = 0.2
            @Editable("same", "Depth", 0...1, in: inputs) var depth: Float = 0.3
            return Scene("Duplicate") { Vase(height: width + depth) }
        }
    }
}
