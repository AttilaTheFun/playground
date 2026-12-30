// The host compiles and runs Swift. The native hosts install a service
// before launch. Android and the browser use generated bindings.

import IsomerFFI

@ExportedEnum
public enum ShakerHostKey: String {
    case host
}

@ExportedInterface(namespace: "shaker_web")
public protocol ShakerHostService {
    /// Comma-separated capabilities include "projects" and "web-run".
    func capabilities() -> String
    /// Compiles one App.swift; "" on success, else the diagnostics.
    func compile(source: String) async throws -> String
    /// Mounts the last successful build full screen; returns a status line.
    /// `project` names the build's home: each project's files and
    /// UserDefaults are its own.
    func run(project: String) async throws -> String
    func stop()
    /// The directory of the web-run page the app serves with a build
    /// (WebRunServer: index.html, the DOM renderer, hot_host.js), made ready
    /// when asked; "" when this host carries none.
    func webRunSite() -> String
    /// The last successful build's wasm file, "" before one.
    func lastBuildPath() -> String
    /// The running build's log lines (load status, print() output).
    func logs() -> String
    /// "wasm" (in-browser toolchain), "dev" (compile server), or "none: <why>".
    func toolchainStatus() -> String
    /// The projects as Shaker kept them before 0.31, in the host's
    /// storage (the page's localStorage, the Android app's old sandbox): a
    /// JSON object of path → base64 contents under `shaker/`, "{}" when
    /// there are none. Read once, when Shaker's own store is empty.
    func legacyFiles() -> String
    /// Driving the running build (the agent's ui_tree/tap/type_text/submit/swipe).
    func uiTree() -> String
    func tap(target: String) async throws -> String
    func typeText(target: String, text: String) async throws -> String
    func submit(target: String) async throws -> String
    func swipe(target: String, dx: Double, dy: Double) async throws -> String
}

/// A native host hands its service over before the runtime starts (the
/// Android app's Kotlin, through the generated binding); the web page puts
/// its own in the dependency dictionary directly.
@ExportedFunction(namespace: "shaker_web")
public func installShakerHost(host: any ShakerHostService) {
    installDependencies([ShakerHostKey.host: host])
}

public enum ShakerHost {
    public nonisolated(unsafe) static var service: (any ShakerHostService)? = {
        // The instance a native host installs, or the factory the web page's
        // dependency builder hands over (swift_ffi's closures, isomer 0.69).
        (dependencies[ShakerHostKey.host] as? () -> any ShakerHostService)?()
            ?? dependencies[ShakerHostKey.host] as? any ShakerHostService
    }()
}

public extension ShakerHostService {
    func supports(_ capability: String) -> Bool {
        capabilities().split(separator: ",").contains { $0 == capability }
    }

    func supportsProjects() -> Bool { supports("projects") }
}
