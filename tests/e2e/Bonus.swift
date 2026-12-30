import SwiftUI

@main
struct BonusApp: App {
    var body: some Scene { WindowGroup { Scoreboard() } }
}

struct Scoreboard: View {
    @State private var score = 0

    var body: some View {
        VStack {
            Text("Score \(score)")
            Button("Bonus") { score += 1; score += 2 }
        }
    }
}
