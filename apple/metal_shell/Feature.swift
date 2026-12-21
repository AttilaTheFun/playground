// Same shell, service and storage as the native app. Only the process
// hosting the shell can present a project or a native browser.
import PlaygroundServices
import SwiftUI

@main
struct PlaygroundMetalFeature: App {
    init() {
        let actions = PlaygroundActions.shared
        ShellBridge.newProject = { actions.newProject() }
        ShellBridge.run = { actions.run() }
        PlaygroundSurfaces.commandAvailability = { canCreate, canRun in
            ShellBridge.availabilityChanged?(canCreate, canRun)
        }
        PlaygroundSurfaces.presentRun = { ShellBridge.presentRun?() }
        PlaygroundSurfaces.presentWeb = { url, title in ShellBridge.presentWeb?(url, title) }
    }

    var body: some Scene {
        WindowGroup("Playground") { PlaygroundRoot() }
    }
}
