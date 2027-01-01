import AppKit
import Foundation
import IsomerHeadless
import ShakerWorkspace
import XCTest

/// A request created by the test runner, outside the imported package.
/// Only an explicit command trial may reach the one-time trust button.
struct CommandCheck: Decodable {
    let nonce, revision, product, source, anchor: String
    let releases, expected: [String]

    enum Failure: Error {
        case invalidRequest, wrongProduct, missingEditor, didNotSave, wrongReview
        case commandFailed(String), timedOut
    }

    @MainActor
    func exercise(_ app: HeadlessApp, root: URL, nonce: String, navigate: @MainActor (String) async throws -> Void) async throws {
        let project = root.appendingPathComponent("Checkout.shaker", isDirectory: true)
        guard self.nonce == nonce, UUID(uuidString: nonce) != nil, !anchor.isEmpty, !expected.isEmpty,
              let folder = try SwiftPackageFolder(opening: project, includingResources: true),
              folder.openingSource(for: product) == source else { throw Failure.invalidRequest }
        let entry = try folder.open(source)
        let original = String(decoding: entry.original, as: UTF8.self)
        guard let insertion = original.range(of: anchor), original.components(separatedBy: anchor).count == 2
        else { throw Failure.invalidRequest }

        var opened = try await app.visible("Checkout", timeout: 30)
        let target = "content-product-" + product
        // The project row can appear before the package index has mounted
        // the Content/Files switch and product list.
        let ready = Date(timeIntervalSinceNow: 30)
        while opened.element(target) == nil && !opened.elements.contains(where: {
            $0.label == "Content" || $0.options.contains("Content")
        }) {
            guard Date() < ready else { throw Failure.wrongProduct }
            try await Task.sleep(for: .milliseconds(100))
            opened = try await app.readControls()
        }
        if opened.element(target) == nil { try await navigate("Content") }
        try await app.visible(target)
        try await app.click(target)
        let screen = try await app.visible(anchor, timeout: 30)
        guard screen.elements.contains(where: { $0.role == "picker" && $0.value == product }),
              screen.elements.contains(where: { $0.role == "textField" && $0.value == original })
        else { throw Failure.wrongProduct }

        // Exercise AppKit's normal text input, including the text delegate,
        // draft, syntax highlighting and autosave. Never write the Swift file here.
        func editor(in view: NSView) -> NSTextView? {
            if let text = view as? NSTextView, text.identifier?.rawValue == "shaker-source",
               text.string == original, text.isEditable, !text.isHiddenOrHasHiddenAncestor { return text }
            for child in view.subviews {
                if let text = editor(in: child) { return text }
            }
            return nil
        }
        // XCTest can leave the app inactive while the document is visible.
        // Target only the unique editor showing the approved source bytes.
        let deadlineForFocus = Date(timeIntervalSinceNow: 8)
        var focused: NSTextView?
        repeat {
            let fields = NSApp.windows.filter(\.isVisible).compactMap { window in
                window.contentView.flatMap { editor(in: $0) }
            }
            guard fields.count < 2 else { throw Failure.missingEditor }
            if let field = fields.first, let window = field.window {
                window.makeKeyAndOrderFront(nil)
                if window.makeFirstResponder(field), window.firstResponder === field {
                    focused = field
                    break
                }
            }
            try await Task.sleep(for: .milliseconds(100))
        } while Date() < deadlineForFocus
        guard let field = focused else { throw Failure.missingEditor }
        let marker = "Edited command " + nonce
        let position = insertion.lowerBound
        let start = original[..<position].lastIndex(of: "\n").map { original.index(after: $0) } ?? original.startIndex
        let indent = original[start..<position]
        guard indent.allSatisfy({ $0 == " " || $0 == "\t" }) else { throw Failure.invalidRequest }
        let change = "print(\"\(marker)\")\n" + indent
        var edited = original
        edited.insert(contentsOf: change, at: position)
        field.insertText(change, replacementRange: NSRange(position..<position, in: original))
        let deadline = Date(timeIntervalSinceNow: 15)
        while try Data(contentsOf: entry.file) != Data(edited.utf8) {
            guard Date() < deadline else { throw Failure.didNotSave }
            try await Task.sleep(for: .milliseconds(100))
        }

        // Check the actual saved selection and dependency closure independently
        // before asking the app for its normal, visible trust review.
        let plan = try NativeProductPlan(package: folder, product: product)
        guard !plan.buildOnly, !plan.usesMacros, plan.localPackages.isEmpty,
              plan.dependencies == releases.sorted(), plan.files[source] == Data(edited.utf8)
        else { throw Failure.wrongReview }
        try await app.click("run-product")
        let review = try await app.visible("Trust, Build and Run Once", timeout: 30)
        let labels = Self.labels(review)
        guard labels.contains(project.path), labels.contains(product), releases.allSatisfy(labels.contains),
              review.element("native-product-stop") == nil,
              review.element("native-product-approve")?.label == "Trust, Build and Run Once"
        else { throw Failure.wrongReview }
        try await app.click("native-product-approve")
        let limit = Date(timeIntervalSinceNow: 420)
        var exited: Date?
        while Date() < limit {
            let state = try await app.readControls()
            let status = state.element("native-product-status")?.label
                ?? state.texts.first { $0.hasPrefix("Exited with status ") || $0 == "Stopped" } ?? ""
            if status == "Exited with status 0" {
                let control = state.element("native-product-output")
                // AppKit can expose selectable text as the element value.
                // Accept only the unique line printed by this invocation.
                let lines = [control?.value, control?.label].compactMap { $0 }
                    .map { $0.split(whereSeparator: \.isNewline).map(String.init) }
                    .first { $0.contains(marker) } ?? []
                guard let start = lines.firstIndex(of: marker) else {
                    let first = exited ?? Date()
                    exited = first
                    guard Date().timeIntervalSince(first) < 3 else {
                        throw Failure.commandFailed("Missing edit marker")
                    }
                    try await Task.sleep(for: .milliseconds(150))
                    continue
                }
                let output = lines[start...].joined(separator: "\n")
                guard expected.allSatisfy(output.contains) else { throw Failure.commandFailed(String(output.suffix(900))) }
                let receipt = [
                    "revision": revision, "product": product, "source": source,
                    "reviewedFiles": String(plan.files.count), "exit": "0",
                    "observed": String(output.prefix(4096)),
                ]
                try JSONEncoder().encode(receipt).write(to: root.appendingPathComponent("Result.json"),
                                                        options: .withoutOverwriting)
                return
            }
            if status.contains("Build failed") || status.hasPrefix("Exited with status ") || status == "Stopped" {
                throw Failure.commandFailed(String(Self.labels(state).suffix(900)))
            }
            try await Task.sleep(for: .milliseconds(400))
        }
        throw Failure.timedOut
    }

    private static func labels(_ screen: HeadlessScreen) -> String {
        (screen.texts + screen.elements.flatMap { [$0.label, $0.value ?? ""] }).joined(separator: "\n")
    }
}
