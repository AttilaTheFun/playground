import SwiftUI

@main
struct Game2048App: App {
    var body: some Scene {
        WindowGroup { NavigationStack { Game2048Screen() } }
    }
}

#Preview { NavigationStack { Game2048Screen() } }
