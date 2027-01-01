import Foundation
import ShakerEditorDescription
import ShakerMedia
import ShakerWorkspace
import Testing

@Test func visualDesignEditsPublishOneReadableInstanceOverrideAndNeverInventDimensions() throws {
    let files = try ProjectTemplate.workshop.files(named: "Bench").mapValues { String(decoding: $0, as: UTF8.self) }
    let content = ProjectContent(sources: files)
    #expect(content.configuration.navigator == .content)
    #expect(content.documents.map(\.primary.editor) == ["Part Design", "Circuit Board"])
    #expect(content.documents.allSatisfy { $0.representations.last?.editor == "Inspector" })
    let entry = try #require(content.documents.first?.primary)
    let plate = try #require(content.design(entry))
    let outputs = Dictionary(uniqueKeysWithValues: plate.model.exports)
    #expect(try ProjectExport.zip(outputs) == plate.archive())
    #expect(Set(outputs.keys) == ["MountingPlate.stl", "MountingPlate.dxf"])
    var values = plate.model.values
    values["width"] = "108.5"
    let model = try #require(FabricationDesign(values: values))
    let edit = try #require(try content.rewrite(.fabrication(model), from: plate))
    #expect(edit.path == entry.path)
    #expect(edit.source == files[entry.path]?.replacingOccurrences(of: "MountingPlate()", with: "MountingPlate(width: 108.5)"))
    let next = content.replacingSource(at: entry.path, with: edit.source, revision: "2")
    let changed = try #require(next.design(entry))
    #expect(Dictionary(uniqueKeysWithValues: changed.model.exports)["MountingPlate.stl"] != outputs["MountingPlate.stl"])
    #expect(throws: EditableSource.Failure.stale) { try next.rewrite(.fabrication(model), from: plate) }
    let restored = next.replacingSource(at: entry.path, with: try #require(files[entry.path]), revision: "3")
    #expect(throws: EditableSource.Failure.stale) { try restored.rewrite(.fabrication(model), from: plate) }
    let invalid = next.replacingSource(at: entry.path, with: edit.source.replacingOccurrences(of: "108.5", with: "20.0"), revision: "4")
    let broken = try #require(invalid.design(entry))
    guard case .unsupported = broken.model else { Issue.record("Invalid bore clearance"); return }
    #expect(throws: ProjectExportError.self) { try broken.archive() }
}

@Test func aBoardMoveIsOneSourceReplacementWithAnExactArchiveAndIndependentUndo() throws {
    let files = try ProjectTemplate.workshop.files(named: "LED").mapValues { String(decoding: $0, as: UTF8.self) }
    let content = ProjectContent(sources: files)
    let entry = try #require(content.documents.last?.primary)
    let document = try #require(content.design(entry))
    guard case .circuit(let board) = document.model else { Issue.record("Expected indicator"); return }
    let original = try #require(files[entry.path])
    #expect(try content.rewrite(.circuit(board), from: document) == nil)
    let moved = try #require(board.moving(.resistor, x: 28, y: 7))
    let edit = try #require(try content.rewrite(.circuit(moved), from: document))
    #expect(edit.source == original.replacingOccurrences(of: "IndicatorBoard()", with: "IndicatorBoard(r1X: 28, r1Y: 7)"))
    let updated = content.replacingSource(at: edit.path, with: edit.source, revision: "moved")
    let package = try #require(updated.design(entry))
    let exported = Dictionary(uniqueKeysWithValues: package.model.exports)
    #expect(try ProjectExport.zip(exported) == package.archive())
    #expect(Set(exported.keys) == ["Board.svg", "Netlist.json", "Parts.csv"])
    for file in moved.exports { #expect(exported[file.name] == file.data) }
    #expect(content.sources[entry.path] == original)
    var hidden = files
    hidden["Editor.swift"] = "let editors = EditorConfiguration(editors: [.source])"
    #expect(ProjectContent(sources: hidden).items.allSatisfy { $0.editor == "Inspector" })
}
