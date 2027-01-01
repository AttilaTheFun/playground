import SwiftUI

@main
struct HackerNewsApp: App {
    var body: some Scene {
        WindowGroup { NavigationStack { HackerNewsScreen() } }
    }
}

#Preview { NavigationStack { HackerNewsScreen() } }
