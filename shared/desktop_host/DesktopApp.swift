// Shaker on Linux and Windows: the shared shell (shared/app) against
// Isomer's SwiftUI, with the desktop host installed before it starts.

import SwiftUI

#if !canImport(ShakerPreviewWorker)
@main
#endif
struct ShakerDesktopApp: App {
    init() {
        ShakerHost.service = DesktopHost()
        DesktopRunLogins.clearSharedStoreOnce()
        // Isomer's desktop hosts have no bundle info yet: the About row's version.
        AppInfo.packagedVersion = DesktopFiles.version
        ShakerSurfaces.run = { onStopped in AnyView(DesktopRunSurface(onStopped: onStopped)) }
    }

    var body: some Scene {
        WindowGroup("Shaker") { ShakerRoot() }
    }
}
