import Foundation

/// The browser host only stores text in this game's local namespace.
@MainActor struct Logbook {
    var directory: String?
    var builtIn: String?
    #if !os(WASI)
    var defaults = UserDefaults.standard
    #endif

    // Only the installed example and standalone game retain the original
    // key. Never seed a new folder from a different flight.
    private var key: String {
        let original = "orbit-lost-chord-log-v1"
        guard let directory, directory != builtIn else { return original }
        return original + ":" + directory
    }

    var conflict: Bool {
        #if os(WASI)
        platformView?.localConflict() == true
        #else
        false
        #endif
    }

    func load() -> FlightLog {
        #if os(WASI)
        let body = platformView?.readLocal(key: key)
        #else
        let body = defaults.string(forKey: key)
        #endif
        return FlightLog(profile: body)
    }

    func save(_ log: FlightLog) -> Bool {
        let body = log.profile
        #if os(WASI)
        return platformView?.writeLocal(key: key, text: body) == true
        #else
        defaults.set(body, forKey: key)
        return true
        #endif
    }
}
