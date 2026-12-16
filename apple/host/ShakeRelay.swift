// One shake, every listener. The iPhone app has three overrides of
// UIWindow's motionEnded, each posting a notification of its own: the Isomer
// module's `.onShake` (isomer's apple/libraries/swift_ui/AppleShake.swift,
// "IsomerDeviceShaken"), which the run cover is left by; the platform
// services' device motion (NativeDeviceMotion.swift, `.isomerDeviceDidShake`),
// which a run's `nextShake` waits on; and Shireworks' kit's shake to report
// (`ShakeReport.requested` with `.shake`). Several extensions overriding one
// Objective-C method leave only one of them in place (whichever the linker
// put last), so a shake arrives as one of the three notifications. This posts
// the other two, so each listener hears every shake whichever override won.

import ApplePlatformServices
import Foundation
import ShireworksKit

#if os(iOS)
@MainActor
enum ShakeRelay {
    /// AppleShake.swift's notification (internal to the Isomer module).
    private static let isomerShaken = Notification.Name("IsomerDeviceShaken")
    private static var observers: [NSObjectProtocol] = []
    /// Set while this posts, so the notifications it posts aren't relayed.
    private static var relaying = false

    static func start() {
        guard observers.isEmpty else { return }
        for name in [isomerShaken, .isomerDeviceDidShake, ShakeReport.requested] {
            let isReport = name == ShakeReport.requested
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { notification in
                // A report asked for from the menu or a button isn't a shake.
                let isShake = !isReport || (notification.object as? ShakeReport.Trigger) == .shake
                MainActor.assumeIsolated { relay(isShake ? name : nil) }
            })
        }
    }

    private static func relay(_ source: Notification.Name?) {
        guard let source, !relaying else { return }
        relaying = true
        defer { relaying = false }
        let center = NotificationCenter.default
        if source != isomerShaken { center.post(name: isomerShaken, object: nil) }
        if source != .isomerDeviceDidShake { center.post(name: .isomerDeviceDidShake, object: nil) }
        if source != ShakeReport.requested { center.post(name: ShakeReport.requested, object: ShakeReport.Trigger.shake) }
    }
}
#else
/// A Mac has nothing to shake.
enum ShakeRelay {
    static func start() {}
}
#endif
