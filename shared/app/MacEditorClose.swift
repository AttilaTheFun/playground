#if os(macOS) && canImport(ShakerProjectLibrary)
import AppKit
import CoreServices
import ShakerWorkspace
import SwiftUI

/// AppKit doesn't ask windowShouldClose when the application quits.
@MainActor final class EditorTerminationDelegate: NSObject, NSApplicationDelegate {
    // A WindowGroup hosts all packages in the same workspace. Handle
    // Finder's open-documents event before the document controller looks
    // for an NSDocument subclass. Leave URL schemes and reopen events to
    // SwiftUI and the host's update integration.
    func applicationWillFinishLaunching(_ notification: Notification) {
        NSAppleEventManager.shared().setEventHandler(
            self, andSelector: #selector(receiveDocuments(_:withReply:)),
            forEventClass: AEEventClass(kCoreEventClass), andEventID: AEEventID(kAEOpenDocuments)
        )
    }

    @objc private func receiveDocuments(_ event: NSAppleEventDescriptor, withReply reply: NSAppleEventDescriptor) {
        guard let items = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject)) else { return }
        // Opening a document replaces the normal open-application event.
        // If no SwiftUI workspace mounted on this turn, request the same
        // window as clicking our Dock icon. Target this process only.
        defer {
            DispatchQueue.main.async {
                guard ShakerActions.shared.hasPendingDocument else { return }
                let reopen = NSAppleEventDescriptor(
                    eventClass: AEEventClass(kCoreEventClass), eventID: AEEventID(kAEReopenApplication),
                    targetDescriptor: NSAppleEventDescriptor(processIdentifier: ProcessInfo.processInfo.processIdentifier),
                    returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID)
                )
                _ = try? reopen.sendEvent(options: .noReply, timeout: 1)
            }
        }
        if let url = items.fileURLValue {
            ShakerActions.shared.openDocument(url)
        } else if items.numberOfItems > 0 {
            for number in 1...items.numberOfItems {
                if let url = items.atIndex(number)?.fileURLValue { ShakerActions.shared.openDocument(url) }
            }
        }
    }

    func application(_ sender: NSApplication, openFiles filenames: [String]) {
        var accepted = false
        for name in filenames {
            if ShakerActions.shared.openDocument(URL(fileURLWithPath: name, isDirectory: true)) {
                accepted = true
            }
        }
        sender.reply(toOpenOrPrint: accepted ? .success : .failure)
    }

    func application(_ sender: NSApplication, openFile filename: String) -> Bool {
        ShakerActions.shared.openDocument(URL(fileURLWithPath: filename, isDirectory: true))
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        for window in sender.windows {
            if let editor = window.delegate as? EditorCloseDelegate, !editor.confirm() {
                return .terminateCancel
            }
        }
        return .terminateNow
    }
}

/// SwiftUI owns this window. Forward all its existing delegate messages
/// except the additional decision on a user-initiated window close.
private final class EditorCloseDelegate: NSObject {
    weak var previous: (any NSWindowDelegate)?
    @MainActor var confirm: () -> Bool = { true }

    override func responds(to selector: Selector!) -> Bool {
        super.responds(to: selector) || previous?.responds(to: selector) == true
    }

    override func forwardingTarget(for selector: Selector!) -> Any? {
        previous
    }
}

extension EditorCloseDelegate: NSWindowDelegate {
    @MainActor func windowShouldClose(_ sender: NSWindow) -> Bool {
        previous?.windowShouldClose?(sender) != false && confirm()
    }
}

/// Mounted only in a window displaying the embedded source editor. Settings
/// and sheet windows keep their own delegates and Close behavior.
struct EditorWindowClose: NSViewRepresentable {
    let confirm: () -> Bool

    final class Anchor: NSView {
        private let proxy = EditorCloseDelegate()
        private weak var installed: NSWindow?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            install()
        }

        func update(_ confirm: @escaping () -> Bool) {
            proxy.confirm = confirm
            install()
        }

        private func install() {
            // After a project switch, an outgoing anchor can still receive
            // updates. Leave the new editor in charge of Close and Quit.
            if installed === window, window?.delegate is EditorCloseDelegate { return }
            uninstall()
            guard let window, window.sheetParent == nil else { return }
            installed = window
            // A project switch can briefly leave both anchors mounted.
            if let outgoing = window.delegate as? EditorCloseDelegate {
                proxy.previous = outgoing.previous
            } else {
                proxy.previous = window.delegate
            }
            window.delegate = proxy
        }

        func uninstall() {
            if let installed, installed.delegate === proxy { installed.delegate = proxy.previous }
            installed = nil
            proxy.previous = nil
        }
    }

    func makeNSView(context: Context) -> Anchor {
        let anchor = Anchor()
        anchor.update(confirm)
        return anchor
    }

    func updateNSView(_ anchor: Anchor, context: Context) { anchor.update(confirm) }

    static func dismantleNSView(_ anchor: Anchor, coordinator: ()) { anchor.uninstall() }
}

@MainActor enum EditorPrompt {
    static func ask(_ names: [String], deleting: WebProject? = nil) -> EditorChanges.Choice {
        let alert = NSAlert()
        alert.alertStyle = .warning
        if let deleting {
            alert.messageText = "Delete “\(deleting.name)”?"
            alert.informativeText = "The project, its code and its chat will be deleted. " +
                (names.isEmpty ? "" : "Your unsaved edits will be lost. ") + "This can’t be undone."
            alert.addButton(withTitle: "Cancel")
            alert.addButton(withTitle: "Delete").hasDestructiveAction = true
            return alert.runModal() == .alertSecondButtonReturn ? .discard : .cancel
        }

        guard let first = names.first else { return .discard }
        alert.messageText = names.count == 1 ? "Save changes to “\(first)”?" : "Save changes to \(names.count) files?"
        var detail = "Your changes will be lost if you don’t save them."
        if names.count > 1 {
            detail += "\n\n" + names.prefix(6).joined(separator: "\n")
            if names.count > 6 { detail += "\nAnd \(names.count - 6) more" }
        }
        alert.informativeText = detail
        alert.addButton(withTitle: names.count > 1 ? "Save All" : "Save")
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        alert.addButton(withTitle: "Discard Changes").hasDestructiveAction = true
        switch alert.runModal() {
        case .alertFirstButtonReturn: return .save
        case .alertThirdButtonReturn: return .discard
        default: return .cancel
        }
    }

    static func failed(_ error: Error) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Shaker kept the editor open."
        alert.informativeText = String(describing: error)
        _ = alert.runModal()
    }
}
#endif
