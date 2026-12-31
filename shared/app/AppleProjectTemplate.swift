#if canImport(ShakerWorkspace) && (os(macOS) || os(iOS))
import Foundation
import ShakerWorkspace

/// File > New Project and the phone's + menu use the same packages.
enum AppleProjectTemplate: String, CaseIterable, Identifiable {
    case app = "SwiftUI App"
    case counter = "Counter"
    case orbit = "Orbit"
    case examples = "Examples · Reading Room and Slalom"

    var id: Self { self }

    func make(at url: URL) throws -> URL {
        switch self {
        case .app:
            try StarterApp.create(named: url.lastPathComponent, in: url.deletingLastPathComponent())
        case .counter:
            try StarterApp.create(named: url.lastPathComponent, in: url.deletingLastPathComponent(),
                                  counter: TemplateSources.byName["Counter.swift"] ?? "")
        case .orbit:
            try OrbitExample.saveFreshCopy(to: url, catalog: WebProjectStore.orbitCatalog)
        case .examples:
            try ExampleLibrary.create(StarterPackage.files, at: url)
        }
    }
}
#endif
