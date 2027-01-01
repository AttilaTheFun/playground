import Foundation
import ShakerWorkspace

/// The desktop attachment grants one draft. Never consult the package's
/// product index, other buffers, custom editors or the file system.
struct ActiveEditors {
  private let file: String
  private let sources: [String: String]
  private let index: EditableSource
  private let sites: [EditableSource.Site]
  private static let limit = ToolError("This editor view is too large. Use the paged source inspector.")

  init(_ draft: EditorConnection.Snapshot) throws {
    try self.init(file: draft.file, source: draft.source)
  }

  private init(file: String, source: String) throws {
    guard file.lowercased().hasSuffix(".swift"), source.utf8.count <= 1_048_576 else { throw Self.limit }
    let sources = [file: source]
    let index = EditableSource(sources: sources)
    let sites = index.sites.filter { $0.modelPath == file && !$0.fields.isEmpty }
    // A short default can occur many times. Bound the expanded values too.
    var bytes = 32_768, fields = 128
    for site in sites {
      bytes -= site.name.utf8.count + site.modelType.utf8.count + (site.editorType?.utf8.count ?? 0)
      fields -= site.fields.count
      for field in site.fields {
        bytes -= field.name.utf8.count + field.value.utf8.count + (field.label?.utf8.count ?? 0)
        guard fields >= 0, bytes >= 0 else { throw Self.limit }
      }
    }
    self.file = file
    self.sources = sources
    self.index = index
    self.sites = sites
  }

  /// Short IDs are meaningful only with the matching attachment and revision.
  private func identifier(_ offset: Int) -> String { "site-\(offset + 1)" }

  var editors: [[String: Any]] {
    sites.enumerated().map { offset, site in
      let fields = site.fields.map { field -> [String: Any] in
        var info: [String: Any] = [
          "name": field.name, "type": field.type, "value": field.value,
          "overridden": field.overrideValue != nil,
        ]
        info["label"] = field.label
        info["minimum"] = field.range?.lowerBound
        info["maximum"] = field.range?.upperBound
        return info
      }
      var description: [String: Any] = [
        "id": identifier(offset), "name": site.name, "model": site.modelType,
        "line": site.line, "column": site.column, "fields": fields,
      ]
      description["editor"] = site.editorType
      return description
    }
  }

  enum Operation { case set(String), pin, clear }

  /// Nil output means no write or undo step. Only pin deliberately adds
  /// an override equal to the current inherited value.
  func replacing(site id: String, field name: String, operation: Operation) throws -> String? {
    guard let offset = sites.indices.first(where: { identifier($0) == id }),
          let field = sites[offset].fields.first(where: { $0.name.utf8.elementsEqual(name.utf8) })
    else { throw ToolError("Unknown editable site or field in this file. Inspect the editors again.") }
    let value: String?
    switch operation {
    case .set(let text):
      guard !text.utf8.elementsEqual(field.value.utf8) else { return nil }
      value = text
    case .pin:
      guard field.overrideValue == nil else { return nil }
      value = field.value
    case .clear:
      guard field.overrideValue != nil else { return nil }
      value = nil
    }
    let site = sites[offset]
    let edit = value.map(EditableSource.Edit.setOverride) ?? .removeOverride
    do {
      let change = try index.rewrite(edit, site: site.id, field: name, sources: sources)
      guard change.path == file else { throw EditableSource.Failure.unsupported }
      let updated = try ActiveEditors(file: file, source: change.source)
      guard updated.sites.indices.contains(offset), updated.sites[offset].id == site.id,
            let result = updated.sites[offset].fields.first(where: { $0.name == name }),
            (result.overrideValue == nil) == (value == nil),
            result.value.utf8.elementsEqual((value ?? field.defaultValue).utf8)
      else { throw EditableSource.Failure.unsupported }
      return change.source
    } catch let failure as EditableSource.Failure {
      throw ToolError(failure.localizedDescription)
    }
  }
}
