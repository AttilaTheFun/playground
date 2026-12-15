// What the Playground asks of its host: compiling, running a build, serving
// it as a web page, driving it, and signing in where the system can. The
// agent's network and key, the app's version and the launch template are the
// app's own, the same on every platform (OpenRouter.swift). The web page implements it in
// index.html (docs/wasm_di.md): compiling runs in a Web Worker
// (swift-frontend.wasm + wasm-ld.wasm when the toolchain bundle is present;
// a dev compile server otherwise), running mounts the build in an overlay
// through hot_host.js, and chat proxies OpenRouter with the key the page
// keeps in localStorage. Android's Kotlin implements it through the
// generated binding; the native hosts (iOS, macOS, Linux, Windows) in Swift,
// setting `PlaygroundHost.service` before the app starts.

import IsomerFFI

@ExportedEnum
public enum PlaygroundHostKey: String {
    case host
}

@ExportedInterface(namespace: "playground_web")
public protocol PlaygroundHostService {
    /// What this host can do, comma-separated: "projects" (it compiles),
    /// "sign-in" (it links an OpenRouter account: `signIn`).
    func capabilities() -> String
    /// Signs in to OpenRouter in the system's web sign-in (PKCE) and returns
    /// the key it gives, which the app keeps (OpenRouter.swift).
    func signIn() async throws -> String
    /// Compiles one App.swift; "" on success, else the diagnostics.
    func compile(source: String) async throws -> String
    /// Mounts the last successful build full screen; returns a status line.
    /// `project` names the build's home: each project's files and
    /// UserDefaults are its own.
    func run(project: String) async throws -> String
    func stop()
    /// Whether the host can also serve the build as a web page (a native
    /// app serving the page itself: the iPhone, the Mac, Android).
    func canRunOnWeb() -> Bool
    /// Serves the last successful build as a web page and returns its URL,
    /// which the shell shows in its web-run sheet (WebRunSheet).
    func runOnWeb() async throws -> String
    /// The running build's log lines (load status, print() output).
    func logs() -> String
    /// "wasm" (in-browser toolchain), "dev" (compile server), or "none: <why>".
    func toolchainStatus() -> String
    /// The OpenRouter key as the host kept it before the app kept its own
    /// (Android's preferences, the page's localStorage), "" when there is
    /// none or the app's store is the same (Apple's Keychain). Read when the
    /// app's store has no key.
    func legacyKey() -> String
    /// Deletes the host's own copy of the key (`legacyKey`): called once the
    /// app's store has it, written and read back, so the secret is kept in
    /// one place and a key cleared in Settings stays cleared.
    func forgetLegacyKey()
    /// The projects as the Playground kept them before 0.31, in the host's
    /// storage (the page's localStorage, the Android app's old sandbox): a
    /// JSON object of path → base64 contents under `playground/`, "{}" when
    /// there are none. Read once, when the Playground's own store is empty.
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
@ExportedFunction(namespace: "playground_web")
public func installPlaygroundHost(host: any PlaygroundHostService) {
    installDependencies([PlaygroundHostKey.host: Lazy<any PlaygroundHostService> { host }])
}

public enum PlaygroundHost {
    public nonisolated(unsafe) static var service: (any PlaygroundHostService)? = {
        (dependencies[PlaygroundHostKey.host] as? Lazy<any PlaygroundHostService>)?.value
            ?? dependencies[PlaygroundHostKey.host] as? any PlaygroundHostService
    }()
}

extension PlaygroundHostService {
    func supports(_ capability: String) -> Bool {
        capabilities().split(separator: ",").contains { $0 == capability }
    }

    func supportsProjects() -> Bool { supports("projects") }
}
