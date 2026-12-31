#if canImport(SwiftUI) && canImport(Metal)
import Foundation

/// The browser host only stores text in this game's local namespace.
@MainActor enum Logbook {
    private static let key = "orbit-lost-chord-log-v1"

    static var persistent: Bool {
        #if os(WASI)
        platformView?.isEditorPreview() != true
        #elseif os(macOS)
        OrbitBenchmark.active == nil
        #else
        true
        #endif
    }

    static func load() -> FlightLog {
        #if os(WASI)
        let body = platformView?.readLocal(key: key)
        #else
        let body = UserDefaults.standard.string(forKey: key)
        #endif
        return FlightLog(profile: body)
    }

    static func save(_ log: FlightLog) -> Bool {
        let body = log.profile
        #if os(WASI)
        return platformView?.writeLocal(key: key, text: body) == true
        #else
        UserDefaults.standard.set(body, forKey: key)
        return true
        #endif
    }
}
#endif
