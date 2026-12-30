// Shaker's host on Apple platforms (iOS and macOS), set as
// `ShakerHost.service` before the app starts: the shared shell's
// compiler and runs. It compiles (ToolchainCompiler: the swift-frontend and
// lld the app carries, or the host toolchain on the simulator), runs a
// build in a WasmView (AppleRun), hands the shared app's web run its bundled
// site (WebRunServer serves it) and signs in to OpenRouter (PKCE). The
// agent's network and key are the shared app's (OpenRouter.swift).

import AuthenticationServices
import CryptoKit
import Foundation
import Isomer
import Metal
import Security
#if os(macOS)
import LocalAuthentication
#endif
#if canImport(AppKit)
import AppKit
#endif
import SwiftUI
#if os(iOS)
import UIKit
#endif

final class AppleHost: ShakerHostService, @unchecked Sendable {
    /// The last successful build (a project's), for run and the web run.
    private var lastBuild: Data?
    private let lastBuildFile = FileManager.default.temporaryDirectory
        .appendingPathComponent("shaker-build-\(UUID().uuidString).wasm")
    private var webBuildPath = ""

    // WasmView exports this build flag exactly where it links GPUTreeView.
    // A host may still have no Metal device, for example in a VM.
    private static let projectRendererAvailable: Bool = {
        #if ISO_GPU_TREE_VIEW
        return MTLCreateSystemDefaultDevice() != nil
        #else
        return false
        #endif
    }()

    // Read once per process, including when a window closes and reopens.
    // The picker always reads the saved value, even during an override.
    static let shellRenderer: String? = {
        guard MTLCreateSystemDefaultDevice() != nil else { return nil }
        let override = ProcessInfo.processInfo.environment["ISO_SHAKER_RENDERER"]
        let saved = UserDefaults.standard.string(forKey: "dev.isomer.shaker.graphics.nextRenderer")
        switch override {
        case "metal", "component": return override
        default: return saved == "metal" ? "metal" : "component"
        }
    }()

    func capabilities() -> String {
        // "engines": a build runs on WasmKit or in a web view (AppleRun.Engine).
        // "timings": a run can show its engine's timings (AppleRunSurface).
        let base = "projects,sign-in,engines,timings,web-run"
        var result = Self.projectRendererAvailable ? base + ",project-renderer" : base
        if let shell = Self.shellRenderer {
            result += ",shell-renderer"
            if shell == "metal" { result += ",shell-metal" }
        }
        return result
    }

    // MARK: Compiling

    func compile(source: String) async throws -> String {
        let work = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("shaker-source-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }
        let file = work.appendingPathComponent("App.swift")
        try Data(source.utf8).write(to: file)
        let result = await Task.detached { Result { try ToolchainCompiler.compile(files: [file]) } }.value
        switch result {
        case .success(let wasm):
            lastBuild = wasm
            // A failed write must never let a web preview use older bytes.
            webBuildPath = ""
            if (try? wasm.write(to: lastBuildFile, options: .atomic)) != nil {
                webBuildPath = lastBuildFile.path
            }
            NSLog("[shaker] compiled %d bytes", wasm.count)
            return ""
        case .failure(let error):
            return (error as? CompileError)?.diagnostics ?? "\(error)"
        }
    }

    func toolchainStatus() -> String {
        ToolchainCompiler.availability ?? "Swift toolchain in the app (swift-frontend and wasm-ld)"
    }

    // MARK: Running

    func run(project: String) async throws -> String {
        guard let wasm = lastBuild else { throw HostError("nothing built yet") }
        await MainActor.run {
            AppleRun.shared.start(.init(wasm: wasm, label: "run", projectID: project, environment: [:]))
        }
        return "running"
    }

    func stop() {
        MainActor.assumeIsolated { AppleRun.shared.stop() }
    }

    func logs() -> String {
        MainActor.assumeIsolated { AppleRun.shared.logs }
    }

    /// The web-run site the app bundles. rules_apple flattens tree-artifact
    /// resources into the bundle root (index.html, hot_host.js, runtime/
    /// beside Info.plist); a named shaker_site folder is taken too.
    static var webRunSite: URL? {
        Bundle.main.url(forResource: "shaker_site", withExtension: nil) ?? Bundle.main.resourceURL
    }

    func webRunSite() -> String { Self.webRunSite?.path ?? "" }

    func lastBuildPath() -> String { webBuildPath }

    // MARK: Driving the run

    func uiTree() -> String { MainActor.assumeIsolated { AppleRun.shared.treeDump() } }
    func tap(target: String) async throws -> String { await MainActor.run { AppleRun.shared.tap(target) } }
    func typeText(target: String, text: String) async throws -> String { await MainActor.run { AppleRun.shared.type(target, text: text) } }
    func submit(target: String) async throws -> String { await MainActor.run { AppleRun.shared.submit(target) } }
    func swipe(target: String, dx: Double, dy: Double) async throws -> String {
        await AppleRun.shared.swipe(target, dx: dx, dy: dy)
    }

    // MARK: Signing in

    /// OpenRouter's PKCE sign-in in the system's web sheet; the app keeps the
    /// key it returns (OpenRouter.swift).
    func signIn() async throws -> String {
        try await OpenRouterSignIn.run()
    }

    // MARK: Settings and the rest

    /// Only migrate a Mac key that this build already has permission to read.
    /// A different signing group requires a fresh sign-in.
    func legacyKey() -> String {
        #if os(macOS)
        guard !UserDefaults.standard.bool(forKey: "shaker.importedOpenRouter") else { return "" }
        let context = LAContext()
        context.interactionNotAllowed = true
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.LoganShire.Playground",
            kSecAttrAccount as String: "openRouter",
            kSecAttrSynchronizable as String: false,
            kSecUseDataProtectionKeychain as String: true,
            kSecUseAuthenticationContext as String: context,
            kSecMatchLimit as String: kSecMatchLimitOne,
            kSecReturnData as String: true,
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
        #else
        return ""
        #endif
    }

    func forgetLegacyKey() {
        #if os(macOS)
        // Record success only after the new key has been read back. Leave
        // the other application's Keychain item alone.
        UserDefaults.standard.set(true, forKey: "shaker.importedOpenRouter")
        #endif
    }

    /// The projects as Shaker kept them before 0.38
    /// (Documents/Projects/<id>/project.json and files/App.swift), in the
    /// shared store's layout (shaker/projects.json, shaker/<id>/App.swift).
    func legacyFiles() -> String {
        let root = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Projects", isDirectory: true)
        let ids = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        var files: [String: JSONValue] = [:]
        var index: [(created: Double, entry: JSONValue)] = []
        for id in ids {
            let directory = root.appendingPathComponent(id, isDirectory: true)
            guard let meta = try? Data(contentsOf: directory.appendingPathComponent("project.json")),
                  let json = parseJSON(String(decoding: meta, as: UTF8.self)), let name = json["name"].string,
                  let source = try? Data(contentsOf: directory.appendingPathComponent("files/App.swift")) else { continue }
            files["shaker/\(id)/App.swift"] = .string(source.base64EncodedString())
            index.append((json["createdAt"].double ?? 0, .object(["id": .string(id), "name": .string(name)])))
        }
        guard !index.isEmpty else { return "{}" }
        let projects = JSONValue.object(["projects": .array(index.sorted { $0.created < $1.created }.map(\.entry)), "selection": .null])
        files["shaker/projects.json"] = .string(Data(projects.encoded().utf8).base64EncodedString())
        return JSONValue.object(files).encoded()
    }
}

struct HostError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

/// OpenRouter's OAuth (PKCE): https://openrouter.ai/auth in a web
/// authentication session (the system's sign-in sheet on the iPhone, its
/// window on the Mac), its code exchanged for a user-scoped key.
@MainActor
enum OpenRouterSignIn {
    /// The app's one link scheme, `shaker` (Applications' Open uses it
    /// too; the sign-in's callback needs no scheme of its own).
    static let callbackScheme = "shaker"

    private final class Anchor: NSObject, ASWebAuthenticationPresentationContextProviding {
        var session: ASWebAuthenticationSession?
        /// The app's key window: a UIWindow on the iPhone, an NSWindow (the
        /// Settings window the sign-in was asked from) on the Mac.
        func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
            #if canImport(UIKit)
            UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first ?? ASPresentationAnchor()
            #else
            NSApp.keyWindow ?? NSApp.mainWindow ?? ASPresentationAnchor()
            #endif
        }
    }
    private static let anchor = Anchor()

    static func run() async throws -> String {
        let verifier = randomVerifier()
        var components = URLComponents(string: "https://openrouter.ai/auth")!
        components.queryItems = [
            URLQueryItem(name: "callback_url", value: callbackScheme + "://auth"),
            URLQueryItem(name: "code_challenge", value: base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
        ]
        let callback: URL = try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(url: components.url!, callbackURLScheme: callbackScheme) { url, error in
                if let url { continuation.resume(returning: url) } else { continuation.resume(throwing: error ?? HostError("sign-in ended")) }
            }
            session.presentationContextProvider = anchor
            session.prefersEphemeralWebBrowserSession = false
            anchor.session = session
            // A session that can't start (no window to anchor it) says so
            // here, never through its handler: answer the sign-in, or it waits.
            if !session.start() {
                continuation.resume(throwing: HostError("the sign-in window could not open"))
            }
        }
        guard let code = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "code" })?.value else {
            throw HostError("OpenRouter returned no code")
        }
        var request = URLRequest(url: URL(string: "https://openrouter.ai/api/v1/auth/keys")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(JSONValue.object([
            "code": .string(code), "code_verifier": .string(verifier), "code_challenge_method": .string("S256"),
        ]).encoded().utf8)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode ?? 500 < 300,
              let key = parseJSON(String(decoding: data, as: UTF8.self))?["key"].string else {
            // The status alone: the body may carry what OpenRouter echoes of
            // the request, which an error shown or logged mustn't.
            throw HostError("key exchange failed (HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0))")
        }
        return key
    }

    private static func randomVerifier() -> String {
        var bytes = [UInt8](repeating: 0, count: 48)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return base64URL(Data(bytes))
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}
