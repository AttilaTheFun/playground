# ShakerWorld

Use the Swift package product `ShakerWorld` or the Bazel target `//:ShakerWorld`.
A `World` owns a simulation and its input history. Keep it on one executor.
Use value types for the state and inputs, and make each step deterministic.

## Record and branch

This lamp brightens one level per tick while its switch is held. A manual
clock advances only when you pass an input. Seeking to tick three restores
the state after three steps. The next input replaces the rest of that take.

```swift
import Foundation
import ShakerWorld

struct Lamp: Entity {
    struct Light: Simulation {
        static let tickRate = 60
        var level = 0

        mutating func step(_ held: Bool) {
            level = min(10, max(0, level + (held ? 1 : -1)))
        }
    }
    let body = Light()
}

let world = World(clock: .init(.manual)) { Lamp() }
for _ in 0..<6 { world.advance(true) }
let bytes = try JSONEncoder().encode(world.recording)
world.seek(to: 3)
world.advance(false)
print(world.state.level)  // 2

try world.load(JSONDecoder().decode(Recording<Lamp.Light>.self, from: bytes))
world.seek(to: world.recording.duration)
print(world.state.level)  // 6
```

A recording stores the initial state, tick rate, duration and input changes.
For imported files, bound the byte count and duration and validate your own
state and controls. Seeking may simulate every tick from the start.

For live play, use `World { Lamp() }` and call `world.advance(at: seconds) { held }`
with a monotonic clock. The first timestamp sets the origin. Duplicate or older
timestamps add no ticks. The clock counts at most 100 ms per update. Call
`world.resynchronize()` when resuming after a pause.

## Show two views of one world

When importing both modules, write `SwiftUI.Animation` for view transitions and `ShakerWorld.Animation` for a value sampled over time.

A `ProjectedEntity` defines the camera and draws each frame. Here one camera
shows red and the other shows blue. Drive the world once outside the drawing
callbacks so both views read the same state. Pass the world above to
`LampPair(world: world)` in a SwiftUI view on the main actor.

```swift
import SwiftUI
import Metal
import ShakerWorld

extension Lamp: ProjectedEntity {
    static var primary: Bool { true }
    static func makeDisplay() {}

    static func draw(_ frame: ViewportFrame, in world: World<Lamp>,
                     through red: Bool, using display: Void) {
        let level = Double(world.state.level) / 10
        let pass = frame.currentRenderPassDescriptor
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColorMake(red ? level : 0, 0, red ? 0 : level, 1)
        guard let command = frame.commandQueue.makeCommandBuffer(),
              let encoder = command.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.endEncoding()
        command.present(frame.currentDrawable)
        command.commit()
    }
}

@MainActor
struct LampPair: View {
    let world: World<Lamp>
    var body: some View {
        HStack {
            Viewport(world)
            Viewport(world, camera: false)
        }
    }
}
```

Each viewport keeps its own display resources. `maximumDisplayScale` caps
the browser surface. Native Apple views use the display's scale.
