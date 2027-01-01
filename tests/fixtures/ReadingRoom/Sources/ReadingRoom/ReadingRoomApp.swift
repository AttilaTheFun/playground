#if canImport(SwiftUI)
import SwiftUI

@main
struct ReadingRoomApp: App {
    init() {
        #if os(macOS)
        ReadingRoomCommandLine.main()
        #endif
    }

    var body: some Scene {
        WindowGroup("Reading Room") { ReadingRoomView() }
        #if os(macOS)
        .defaultSize(width: 720, height: 760)
        #endif
    }
}
#endif
