// Same shell, service and storage as the native app. Only the process
// hosting the shell can present a project or a native browser.
import ShakerServices
import SwiftUI

@main
struct ShakerMetalFeature: App {
    init() {
        let actions = ShakerActions.shared
        ShellBridge.newProject = { actions.newProject() }
        ShellBridge.run = { actions.run() }
        ShakerSurfaces.commandAvailability = { canCreate, canRun in
            ShellBridge.availabilityChanged?(canCreate, canRun)
        }
        ShakerSurfaces.presentRun = { ShellBridge.presentRun?() }
        ShakerSurfaces.presentWeb = { url, title in ShellBridge.presentWeb?(url, title) }
    }

    var body: some Scene {
        WindowGroup("Shaker") { ShakerRoot() }
    }
}
