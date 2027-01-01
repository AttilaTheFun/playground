import SwiftUI

@main
struct MemeCreatorApp: App {
    var body: some Scene {
        WindowGroup { NavigationStack { MemeCreatorScreen() } }
    }
}

#Preview { NavigationStack { MemeCreatorScreen() } }
