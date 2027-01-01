import SwiftUI

struct ApplauseScreen: View {
    @State private var claps = 0

    var body: some View {
        VStack(spacing: 16) {
            Text("Applause").font(.title)
            Text("Claps: \(claps)")
            Button("Clap") { claps += 1 }
                .buttonStyle(.borderedProminent)
        }
        .padding()
    }
}
