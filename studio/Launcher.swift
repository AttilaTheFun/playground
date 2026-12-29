import ShakerStudio
import SwiftUI

@main
struct Studio: App {
    var body: some Scene {
        #if os(macOS)
            WindowGroup("Shaker Studio") { StudioRoot().frame(minWidth: 760, minHeight: 540) }
                .defaultSize(width: 1340, height: 810)
                .commands { StudioCommands() }
        #else
            WindowGroup("Shaker Studio") { StudioRoot() }
        #endif
    }
}
