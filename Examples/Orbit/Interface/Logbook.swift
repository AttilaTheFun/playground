#if canImport(SwiftUI) && canImport(Metal)
import Foundation

/// The browser host only stores text in this game's local namespace.
@MainActor enum Logbook {
    private static let key = "orbit-lost-chord-log-v1"

    static func load() -> FlightLog {
        #if os(WASI)
        let body = platformView?.readLocal(key: key)
        #else
        let body = UserDefaults.standard.string(forKey: key)
        #endif
        return FlightLog(profile: body)
    }

    static func save(_ log: FlightLog) {
        #if os(macOS)
        if OrbitBenchmark.active != nil { return }
        #endif
        let body = log.profile
        #if os(WASI)
        _ = platformView?.writeLocal(key: key, text: body)
        #else
        UserDefaults.standard.set(body, forKey: key)
        #endif
    }
}
#endif
