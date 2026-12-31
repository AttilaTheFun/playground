// What the app's commands ask of the shell: the Mac's menu bar and an
// iPad's keyboard (apple/host's ShakerCommands: File › New Project ⌘N,
// Project › Run ⌘R). The commands live in the scene, the state they act on
// in the shell's views, so a command counts its request here and the view
// that answers it (ShakerRoot, the ProjectView open) watches the count;
// the views say back what can be asked (a project is open).

import Observation

@MainActor @Observable
public final class ShakerActions {
    public static let shared = ShakerActions()

    /// Whether the host makes projects (New Project).
    public internal(set) var canMakeProjects = false
    /// Whether a project is open (Run).
    public internal(set) var projectOpen = false

    /// Each command's requests, counted.
    private(set) var newProjectRequests = 0
    #if os(macOS)
    var settingsPane: String? = "general"
    #endif
    #if os(macOS) || os(Linux)
    // Do not present a second editor over an unsaved source sheet.
    var projectSheetOpen = false
    var creatingProject = false
    public var canEditSource: Bool { canMakeProjects && !projectSheetOpen && !creatingProject }
    private(set) var editSourceRequests = 0
    public func editSource() {
        if canEditSource { editSourceRequests += 1 }
    }
    #endif

    #if os(macOS)
    enum LibraryRequest { case restoreOrbit, restoreExamples, revealBackups, revealRecovery, openFile }
    private(set) var libraryRequest: LibraryRequest?
    private(set) var libraryRequests = 0
    func request(_ item: LibraryRequest) {
        libraryRequest = item
        libraryRequests += 1
    }

    private(set) var newPackageRequests = 0
    public func newPackage() { newPackageRequests += 1 }
    private(set) var openPackageRequests = 0
    public func openPackage() { openPackageRequests += 1 }
    #endif
    private(set) var runRequests = 0

    public func newProject() { newProjectRequests += 1 }
    public func run() { runRequests += 1 }
}
