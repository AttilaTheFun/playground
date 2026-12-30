import Foundation

/// All three names belong to the project that produced the running bytes.
/// Keep the storage locations used by existing projects unchanged.
struct AppleRunIdentity {
    let home: URL
    let bundleIdentifier: String
    let keychainNamespace: String

    init(projectID: String, support: URL = FileManager.default.urls(
        for: .applicationSupportDirectory, in: .userDomainMask)[0]) {
        home = support.appendingPathComponent("runs", isDirectory: true)
            .appendingPathComponent(projectID, isDirectory: true)
        bundleIdentifier = "dev.isomer.shaker.run." + projectID
        keychainNamespace = "shaker." + projectID
    }
}
