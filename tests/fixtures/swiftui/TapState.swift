import SwiftUI

// Exercise state identity, text interpolation, button dispatch and a
// navigation title with the same small input on native and web workers.
struct TapState: View {
    @State private var count = 0

    var body: some View {
        VStack {
            Text("Hello from Isomer!")
            Text("Tapped \(count) times")
            Button("Tap me") { count += 1 }
        }
        .navigationTitle("Test taps")
    }
}

@main
struct TapApp: App {
    var body: some Scene { WindowGroup { NavigationStack { TapState() } } }
}
