#if !SWIFT_PACKAGE
import SlalomGame
#endif
import SwiftUI

@main
struct SlalomApp: App {
    var body: some Scene {
        WindowGroup { SlalomScene() }
        #if os(macOS)
        .defaultSize(width: 480, height: 800)
        #endif
    }
}
