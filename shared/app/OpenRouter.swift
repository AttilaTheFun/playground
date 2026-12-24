// The agent's OpenRouter account, the same on every platform: its key in the
// system's secure store (Isomer's `SecureStore`: the Keychain on Apple's
// platforms, sealed by the Android Keystore on Android, the origin's storage
// on the web), and the chat request over URLSession (Isomer's networking
// off Apple's platforms). Nothing here is a host's: a host only signs in,
// where it can (`PlaygroundHostService.signIn`).

import Foundation
// Linux's corelibs keep URLSession here; on Android and the web it is
// Isomer's FoundationNetworking, the same URLSession.
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Isomer

enum OpenRouter {
    /// The Keychain item the Playground has always kept its key in on Apple's
    /// platforms (service and account), so a signed-in Playground stays signed
    /// in; elsewhere, the store's own item by the same names.
    private static let store = SecureStore(service: "com.LoganShire.Playground")
    private static let account = "openRouter"

    /// The key: the stored one, or ISO_PLAYGROUND_OPENROUTER_KEY for a
    /// headless run.
    static var key: String? {
        if let stored = try? store.string(for: account), !stored.isEmpty { return stored }
        let environment = ProcessInfo.processInfo.environment["ISO_PLAYGROUND_OPENROUTER_KEY"] ?? ""
        return environment.isEmpty ? nil : environment
    }

    static var hasKey: Bool { key != nil }

    /// Keeps `key`, or forgets the stored one when it is empty.
    static func setKey(_ key: String) {
        if key.isEmpty {
            try? store.remove(account)
        } else {
            try? store.set(key, for: account)
        }
    }

    /// A key the host kept before the shared store had one (Android's
    /// preferences, the page's localStorage), moved here once: the host's
    /// copy is deleted as soon as the store holds its own key, so the host's
    /// earlier copy is not left behind. If the store has no key yet, the legacy one is
    /// written and read back the same first; otherwise it stays where it was,
    /// to be moved at the next launch.
    static func moveLegacyKey() {
        guard let host = PlaygroundHost.service else { return }
        let legacy = host.legacyKey()
        guard !legacy.isEmpty else { return }
        // The store already holds its own key (not merely the environment's):
        // the host's copy is now redundant, so drop it.
        if let stored = try? store.string(for: account), !stored.isEmpty {
            host.forgetLegacyKey()
            return
        }
        do {
            try store.set(legacy, for: account)
            guard try store.string(for: account) == legacy else {
                playgroundLog("[playground] the OpenRouter key read back differently; the host keeps its copy")
                return
            }
            host.forgetLegacyKey()
        } catch {
            playgroundLog("[playground] the OpenRouter key stays where the host kept it: \(error)")
        }
    }

    /// POSTs a chat-completions body (JSON, no key) and returns the response's JSON.
    static func chat(body: String) async throws -> String {
        guard let key else { throw OpenRouterError.noKey }
        var request = URLRequest(url: URL(string: "https://openrouter.ai/api/v1/chat/completions")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 300
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("https://github.com/AttilaTheFun/isomer", forHTTPHeaderField: "HTTP-Referer")
        request.setValue("Isomer Playground", forHTTPHeaderField: "X-Title")
        request.httpBody = Data(body.utf8)
        let (data, _) = try await URLSession.shared.data(for: request)
        return String(decoding: data, as: UTF8.self)
    }
}

enum OpenRouterError: Error, CustomStringConvertible {
    case noKey

    var description: String {
        switch self {
        case .noKey: "no OpenRouter key: sign in or add one in Settings"
        }
    }
}

/// What the app's About row shows: its Info.plist's version on Apple's
/// platforms, and the same from Isomer's runtime on Android (its
/// versionName) and the web (the page's). Isomer's desktop hosts have no
/// bundle info yet, so the Linux and Windows host gives its packaged version
/// (`packagedVersion`) before the app starts.
enum AppInfo {
    nonisolated(unsafe) static var packagedVersion: String?

    static var version: String {
        let bundled = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        return bundled.isEmpty ? packagedVersion ?? "" : bundled
    }

    /// `ISO_PLAYGROUND_TEMPLATE=<name>` in the launch environment (on the web,
    /// the page's `?ISO_PLAYGROUND_TEMPLATE=` query: the splash's "Edit this
    /// page"): the project to open, made from that template when it is not
    /// there.
    static var requestedTemplate: String {
        ProcessInfo.processInfo.environment["ISO_PLAYGROUND_TEMPLATE"] ?? ""
    }
}
