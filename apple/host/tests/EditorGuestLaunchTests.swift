import IsomerWasmKitRuntime
import XCTest

final class EditorGuestLaunchTests: XCTestCase {
    func testMissingTimerExplainsWhyTheAppCannotStart() async throws {
        try await MainActor.run {
            let runtime = WasmKitRuntime()
            // A valid empty Wasm module launches but exports no functions.
            try runtime.launch(wasm: [0, 97, 115, 109, 1, 0, 0, 0], hostImports: .init(
                onRenderTree: { _ in }, onLog: { _ in }, epochMillis: { 0 }, onScheduleRender: {}))
            XCTAssertThrowsError(try EditorGuestLaunch.registerTimer { try runtime.call($0, []) }) { error in
                let message = EditorGuestLaunch.failureMessage("Load failed: \(error)")
                XCTAssertEqual(message, error.localizedDescription)
                XCTAssertTrue(message?.contains("Swift timer entry point") == true)
                XCTAssertTrue(message?.contains("Rebuild") == true)
            }
        }
    }

    func testRegistrationAndOtherFailures() throws {
        var calls: [String] = []
        try EditorGuestLaunch.registerTimer { calls.append($0) }
        XCTAssertEqual(calls, ["swift_ffi_platform_services_register_TimerService"])
        XCTAssertNil(EditorGuestLaunch.failureMessage("Loaded Slalom"))

        for failure in [WasmKitRuntimeError.missingExport("other"), .launchFailed("invalid module")] {
            XCTAssertThrowsError(try EditorGuestLaunch.registerTimer { _ in throw failure }) { error in
                XCTAssertEqual(EditorGuestLaunch.failureMessage("Load failed: \(error)"), failure.description)
            }
        }
    }
}
