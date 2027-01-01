import ShakerEditorDescription

/// A product row can open a source without replacing the Content sidebar.
/// The toolbar's Run selection is independent of the document on display.
public enum ProjectDetail: Sendable, Equatable {
    case documents, source, productSource

    public init(configuration: EditorConfiguration, navigator: EditorConfiguration.Navigator,
                offersGallery: Bool, path: String, requestedSource: String?) {
        if navigator == .files && path == "Editor.swift" {
            self = .source
        } else if !configuration.allowsSource {
            self = .documents
        } else if navigator == .content && offersGallery {
            self = requestedSource == path ? .productSource : .documents
        } else {
            self = .source
        }
    }
}

extension SwiftPackageFolder {
    /// A picker change follows the previous entry only. A deliberately
    /// selected helper, preview source or manifest stays open.
    public func followingProductEntry(from product: String, to next: String, selected path: String) -> String? {
        guard product != next, path != "Package.swift", path != "Editor.swift",
              openingSource(for: product) == path,
              let entry = openingSource(for: next), entry != "Package.swift", entry != "Editor.swift" else { return nil }
        return entry
    }
}
