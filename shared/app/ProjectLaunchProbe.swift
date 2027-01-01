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
        return ProjectLaunchProbe(nonce: nonce.uuidString)
    }()

    enum Row: String {
        case examples = "Examples"
    }

    private let receipt: URL
    private let documentName: String
    private var visible: Set<String> = []
    private var openedSource = false
    private var openedDocument = false

    func didOpenPackage(_ url: URL, store: WebProjectStore) {
        guard url.lastPathComponent == documentName else { return }
        openedDocument = true
        appeared(store)
    }

    func didOpenSource(_ store: WebProjectStore) {
        openedSource = true
        appeared(store)
    }

    private init(nonce: String) {
        receipt = ShakerFiles.url(".startup-\(nonce).json")
        documentName = "Launch-\(nonce).shaker"
    }

    func appeared(_ store: WebProjectStore, row: Row? = nil) {
        if let row { visible.insert(row.rawValue) }
        var errors: [String] = []
        if store.examplesError != nil { errors.append(Row.examples.rawValue) }
        let report = ["rows": visible.sorted(), "errors": errors, "opened": openedSource ? ["source"] : [],
                      "document": openedDocument ? ["opened"] : []]
        // Missing or unreadable receipts fail the proof too.
        try? JSONEncoder().encode(report).write(to: receipt, options: .atomic)
    }
}
#endif
