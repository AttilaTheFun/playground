#if canImport(ShakerWorkspace) && (os(macOS) || os(iOS))
import UniformTypeIdentifiers

extension UTType {
    static let shakerPackage = UTType(exportedAs: "com.LoganShire.Shaker.project", conformingTo: .package)
}
#endif
