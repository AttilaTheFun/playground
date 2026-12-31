#if canImport(SwiftUI)
#if !SWIFT_PACKAGE && canImport(SlalomGame)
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
#else
/// A repeatable twelve-second run for SwiftPM hosts without a display.
@main
enum SlalomSample {
    static func main() {
        var run = Run(phase: 0, score: 0, x: 180, speed: 0, distance: 0, gate: 0, time: 0, flash: 0)
        run = step(run, 0, 180, 2)
        for _ in 0..<720 where run.phase == 1 {
            run = step(run, 1 / 60, center(run.gate), 1)
        }
        print("Slalom  •  \(Int(run.score)) gates  •  \(drawFrame(run).count) drawing commands")
    }
}
#endif
