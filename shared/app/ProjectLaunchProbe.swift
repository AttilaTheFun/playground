#if (os(iOS) || os(macOS)) && canImport(ShakerWorkspace)
import Foundation

/// The release proof runs on hosts without Accessibility. Observe the built-in
/// rows that SwiftUI actually presents in a fresh process, with no project
/// names, paths or error text from the user's library in the receipt.
@MainActor
final class ProjectLaunchProbe {
    static let current: ProjectLaunchProbe? = {
        guard let value = ProcessInfo.processInfo.environment["ISO_SHAKER_PROJECTS_PROBE"],
              let nonce = UUID(uuidString: value) else { return nil }
        return ProjectLaunchProbe(receipt: ShakerFiles.url(".startup-\(nonce.uuidString).json"))
    }()

    enum Row: String {
        case orbit = "Orbit"
        case examples = "Examples"
        case previousExamples = "Examples (Previous)"
    }

    private let receipt: URL
    private var visible: Set<String> = []

    private init(receipt: URL) { self.receipt = receipt }

    func appeared(_ store: WebProjectStore, row: Row? = nil) {
        if let row { visible.insert(row.rawValue) }
        var errors: [String] = []
        if store.orbitError != nil { errors.append(Row.orbit.rawValue) }
        if store.examplesError != nil { errors.append(Row.examples.rawValue) }
        let report = ["rows": visible.sorted(), "errors": errors]
        // Missing or unreadable receipts fail the proof too.
        try? JSONEncoder().encode(report).write(to: receipt, options: .atomic)
    }
}
#endif
