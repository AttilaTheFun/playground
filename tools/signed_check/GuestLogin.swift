import Foundation

/// A new editor HOME has no login keychain. Without it the signed app
/// stops at a modal prompt on its first SecItemAdd. Use only the guest's
/// fresh directory, never the build user's keychains or signing identity.
struct GuestLogin {
    let home: URL
    let perform: ([String]) throws -> Result

    /// Only read the job user's settings. Never print their contents or
    /// try to repair a mismatch by changing them.
    func keepingUserSettings(read: ([String]) throws -> Result, _ test: () throws -> Void) throws {
        func settings() throws -> [String] {
            try ["default-keychain", "list-keychains"].map { command in
                let result = try read([command, "-d", "user"])
                try result.requireSuccess(command)
                return result.output
            }
        }
        let before = try settings()
        let outcome = Swift.Result { try withKeychain(test) }
        guard try settings() == before else {
            throw Failure("Changed the job user's default keychain or search list")
        }
        try outcome.get()
    }

    func withKeychain(_ test: () throws -> Void) throws {
        let files = FileManager.default
        let library = home.appendingPathComponent("Library")
        let keychains = library.appendingPathComponent("Keychains")
        let path = keychains.appendingPathComponent("login.keychain-db").path
        try files.createDirectory(at: library.appendingPathComponent("Preferences"), withIntermediateDirectories: true)
        try files.createDirectory(at: keychains, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])

        @discardableResult
        func run(_ action: String, _ args: [String]) throws -> String {
            let result = try perform([action] + args)
            try result.requireSuccess(action)
            return result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard try run("list-keychains", ["-d", "user"]).isEmpty else {
            throw Failure("Expected an empty keychain list in the private editor home")
        }
        try run("create-keychain", ["-p", UUID().uuidString + UUID().uuidString, path])
        let outcome = Swift.Result {
            // A newly created keychain is already unlocked.
            for command in ["default-keychain", "list-keychains"] {
                try run(command, ["-d", "user", "-s", path])
            }
            try run("set-keychain-settings", [path])
            guard files.fileExists(atPath: path) else { throw Failure("Missing disposable login keychain") }
            try test()
        }
        try run("delete-keychain", [path])
        try outcome.get()
    }
}
