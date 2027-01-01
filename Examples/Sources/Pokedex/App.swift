import SwiftUI

@main
struct PokedexApp: App {
    @State private var store = PokedexStore()

    var body: some Scene {
        WindowGroup {
            NavigationStack { PokedexScreen() }
                .environment(store)
        }
    }
}

#Preview {
    NavigationStack { PokedexScreen() }
        .environment(PokedexStore())
}
