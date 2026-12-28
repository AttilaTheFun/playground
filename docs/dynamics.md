# Knock a vase off a counter

Add the ShakerScene, Physics and Destruction products from this package. A modifier records properties on an object. The systems in a PhysicsWorld use them when simulating the scene.

```swift
import ShakerScene
import Physics
import Destruction

let scene = Scene("Ceramic study") {
    Node("floor", geometry: .box(size: [12, 0.1, 12]))
        .positioned([0, -0.05, 0]).collider()
    Node("counter", geometry: .box(size: [1, 0.08, 0.8]))
        .positioned([0, 0.86, 0]).oak().collider()
    Vase()
        .positioned([0.32, 0.9, 0])
        .physical(mass: 0.65)
        .destructible(energy: 0.8)
}

var world = try PhysicsWorld(scene, systems: [FractureSystem()])
try world.applyImpulse([1.25, 0, 0], to: "vase")
for _ in 0..<120 {
    try world.step()
    for hit in world.impacts {
        print(hit.body, hit.surface, hit.energy)
    }
}
```

The original scene remains editable. Each step advances 1/120 second. Read `world.scene` for the resulting transforms and fragments. Create another world from the original to restart. Omit the Destruction import, modifier and system to keep the vase intact.

Mass is in kilograms, impulse in newton-seconds and breaking energy in joules. Applying an impulse at a world point also imparts angular velocity. The break threshold uses normal impact speed and effective mass at contact. A vase splits into three bands with staggered cuts along its original rings and radial divisions. Each piece has closed cut faces and receives a share of the original mass according to volume.

## Limits

This preview models root-level rigid meshes landing on horizontal top faces of axis-aligned static boxes. Side walls, stacked dynamic bodies and collisions between individual fragments are outside this first solver. It uses discrete steps and a scalar inertia estimate. Thin obstacles can be skipped at high speed. Fracture is procedural, with approximate scattering. The current fracture system recognizes the parametric vase. Other shapes keep their component data and stay intact.
