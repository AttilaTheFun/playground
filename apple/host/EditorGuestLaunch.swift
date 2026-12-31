import Foundation
import IsomerWasmKitRuntime

enum EditorGuestLaunch {
    private static let timer = "swift_ffi_platform_services_register_TimerService"

    struct MissingTimer: LocalizedError, CustomStringConvertible {
        var description: String {
            "This build is missing the Swift timer entry point. Rebuild the project with a compatible version of Shaker."
        }
        var errorDescription: String? { description }
    }

    static func registerTimer(_ call: (String) throws -> Void) throws {
        do {
            try call(timer)
        } catch WasmKitRuntimeError.missingExport(let name) where name == timer {
            throw MissingTimer()
        }
    }

    // WasmFeatureRuntime reports the launch error through WasmView's status.
    static func failureMessage(_ status: String) -> String? {
        let prefix = "Load failed: "
        return status.hasPrefix(prefix) ? String(status.dropFirst(prefix.count)) : nil
    }
}
