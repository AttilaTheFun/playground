import Darwin
import Foundation
import ShakerServices
import SwiftUI

/// No worker entry points or launch hooks. Validate the runner's disposable
/// profile before the first Shaker view, store or preferences object exists.
@main
enum EditorControlEntry {
    @MainActor static func main() {
        let environment = ProcessInfo.processInfo.environment
        let runner = Bundle.main.bundleURL.deletingLastPathComponent().resolvingSymlinksInPath()
        let files = FileManager.default
        let support = runner.appendingPathComponent("Library/Application Support", isDirectory: true)
        guard runner.lastPathComponent.hasPrefix("test_tmp_dir."),
              environment["ISO_DRIVER"] == "none",
              !environment.keys.contains(where: { $0.hasPrefix("ISO_SHAKER_") }),
              ["HOME", "CFFIXED_USER_HOME", "TMPDIR"].allSatisfy({ key in
                  guard let value = environment[key], value.hasPrefix("/") else { return false }
                  return URL(fileURLWithPath: value, isDirectory: true).resolvingSymlinksInPath().path == runner.path
              }),
              files.urls(for: .applicationSupportDirectory, in: .userDomainMask)
                  .first?.resolvingSymlinksInPath().path == support.path,
              !files.fileExists(atPath: support.appendingPathComponent("shaker").path),
              !files.fileExists(atPath: support.appendingPathComponent("playground").path)
        else {
            FileHandle.standardError.write(Data("Expected a fresh isolated editor test profile.\n".utf8))
            exit(78)
        }

        UserDefaults.standard.register(defaults: [
            "shaker.project.preview": false,
            "dev.isomer.shaker.mcp.access.v2": "off",
        ])
        ShakerHost.service = EditorOnly()
        ShakerSurfaces.codeEditor = { text, name in AnyView(CodeEditor(text: text, fileName: name)) }
        // A command trial opens the disposable document through the same
        // queue used for a Launch Services request. It cannot start a run.
        if let nonce = environment["SHAKER_EDITOR_TEST_COMMAND"] {
            let project = runner.appendingPathComponent("Checkout.shaker", isDirectory: true)
            guard UUID(uuidString: nonce) != nil,
                  project.resolvingSymlinksInPath().path == project.path,
                  ShakerActions.shared.openDocument(project) else { exit(78) }
        }
        EditorWindow.main()
    }
}

private struct EditorWindow: App {
    var body: some Scene {
        Window("Shaker Editor Test", id: "editor-test") {
            ShakerRoot().frame(minWidth: 920, minHeight: 620)
        }
        .restorationBehavior(.disabled)
        .defaultLaunchBehavior(.presented)
        .defaultSize(width: 1200, height: 860)
        .commands { NavigationCommands() }
    }
}

private struct NavigationCommands: Commands {
    @FocusedValue(\.projectPanes) private var panes
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Open Editor Workspace") { openWindow(id: "editor-test") }
            // Like the command trial, deliver only a document owned by
            // this disposable host through the app's normal open queue.
            Button("Open Test Album") { openFixture("Audio.shaker") }
            Button("Open Test Deck") { openFixture("Talk.shaker") }
            Button("Open Test Document") { openFixture("Notes.shaker") }
            Button("Open Test Spreadsheet") { openFixture("Budget.shaker") }
            ProjectNavigationButtons.quickOpen(panes)
        }
        SidebarCommands()
        CommandGroup(after: .sidebar) { ProjectNavigationButtons.reveal(panes) }
    }

    @MainActor private func openFixture(_ name: String) {
        let runner = Bundle.main.bundleURL.deletingLastPathComponent().resolvingSymlinksInPath()
        let project = runner.appendingPathComponent(name, isDirectory: true)
        if project.resolvingSymlinksInPath().path == project.path {
            ShakerActions.shared.openDocument(project)
        }
    }
}

/// No previous installation to migrate and no hosted Wasm compiler or guest.
/// A package's native SwiftPM action uses the editor's separate review panel.
private final class EditorOnly: ShakerHostService, Sendable {
    func capabilities() -> String { "projects" }
    func legacyFiles() -> String { "{}" }
    func toolchainStatus() -> String { "none: editor controls test" }
    func webRunSite() -> String { "" }
    func lastBuildPath() -> String { "" }
    func logs() -> String { "" }
    func uiTree() -> String { "" }
    func stop() {}
    func compile(source: String) async throws -> String { fatalError("Unexpected compile") }
    func run(project: String) async throws -> String { fatalError("Unexpected run") }
    func tap(target: String) async throws -> String { fatalError("Unexpected guest") }
    func typeText(target: String, text: String) async throws -> String { fatalError("Unexpected guest") }
    func submit(target: String) async throws -> String { fatalError("Unexpected guest") }
    func swipe(target: String, dx: Double, dy: Double) async throws -> String { fatalError("Unexpected guest") }
}
