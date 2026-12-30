import Foundation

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

    /// `ISO_SHAKER_TEMPLATE=<name>` in the launch environment (on the web,
    /// the page's `?ISO_SHAKER_TEMPLATE=` query: the splash's "Edit this
    /// page"): the project to open, made from that template when it is not
    /// there.
    static var requestedTemplate: String {
        ProcessInfo.processInfo.environment["ISO_SHAKER_TEMPLATE"] ?? ""
    }
}
