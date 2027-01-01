# Knock a vase off a counter

Add the ShakerScene, Physics and Destruction products from this package. A modifier records properties on an object. The systems in a PhysicsWorld use them when simulating the scene.

```swift
import ShakerScene
import Physics
import Destruction

struct CeramicVase: Model {
    @SceneInput("weight", "Weight", 0.01...10, unit: "kg") var weight: Float = 0.65

    var node: Node {
        Vase()
            .physical(mass: self.weight)
            .destructible()
    }
}

let scene = Scene("Ceramic study") {
    Node("floor", geometry: .box(size: [12, 0.1, 12]))
        .positioned([0, -0.05, 0]).collider()
    Node("counter", geometry: .box(size: [1, 0.08, 0.8]))
        .positioned([0, 0.86, 0]).oak().collider()
    CeramicVase().positioned([0.32, 0.9, 0])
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

Change the weight on a CeramicVase instance before putting it in the scene. Each evaluation of its node copies the current weight into the rigid body. A previously constructed node keeps its own mass. In the scene inspector, edit Mass on the rigid body. See also [live input controls](studio.md#drive-modifiers-from-the-inspector).

The original scene remains editable. Each step advances 1/120 second. Read `world.scene` for the resulting transforms and fragments. Create another world from the original to restart. Omit the Destruction import, modifier and system to keep the vase intact.

Mass is in kilograms, impulse in newton-seconds and breaking energy in joules. Applying an impulse at a world point also imparts angular velocity. The break threshold uses normal impact speed and effective mass at contact. A vase splits into three bands with staggered cuts along its original rings and radial divisions. Each piece has closed cut faces and receives a share of the original mass according to volume.

## Choose how a prop reacts

A plain `Vase()` stays outside the simulation. Add `.physical(mass:)` to receive gravity, impulses and collisions. Add `.destructible()` and install `FractureSystem()` in the world to allow breakage. Destruction on its own adds no rigid body.

Choose one failure model. `.destructible(energy: 0.8)` needs a single impact of at least 0.8 J. With `.destructible(health: 100)`, each joule of normal impact energy costs 100 points. Four impacts of 0.25 J each will break this vase. Crossing each eighth of its health adds a visible fissure, and the final hit replaces the vase with shards. These modifiers occupy the same slot. The last one wins.

```swift
let target = Vase().physical(mass: 0.65).destructible(health: 100)
let shot = Node("ball", geometry: .sphere(radius: 0.01))
    .positioned([-0.4, 0.19, 0]).physical(mass: 0.1)
let study = Scene("Glancing blow") { target; shot }
var test = try PhysicsWorld(study, gravity: 0, systems: [FractureSystem()])
try test.applyImpulse([0.3, 0, 0], to: "ball")
for _ in 0..<24 { try test.step() }
if let current = test.scene.node(at: "vase"), let state = Durability(node: current) {
    print(state.remaining)
}
```

The health and damage fields travel with the simulated node. Save `test.scene` to keep the damage. The original scene still contains an intact vase.

## Moving contacts

A uniformly scaled sphere sweeps against the other body's triangles, including the inside of an open vase. Add `.contactSphere(radius: 0.005, at: [0, 0.16, 0])` to a moving object to test a local point such as an arrowhead. The node must have uniform scale. The contact sphere replaces the moving object's collision shape against other moving bodies. Its visual geometry and contacts with horizontal supports stay unchanged.

Other moving pairs use swept oriented bounds. Each body receives an impact event with its own outward reaction normal, the other object's ID and the same contact energy. Count only one of the two events when totaling energy.

## Aim and replay

Choose **Open → Vase** in Studio. Select the vase and choose **Health** in the inspector. Choose **Shoot → Light**, then click the vase near its middle. Pause to inspect the fissures. Select **Heavy** and click the vase again. Choose **Start → Play** to replay both impacts. Undo removes the last shot. Each ball appears in the hierarchy with editable mass and velocity.

**Physical** and **Breakable** switch the systems on and off independently. A vase needs both to break on impact. Reapplying a modifier after removing it uses its defaults. Building `Finish.swift` reapplies the systems authored in Swift. The study's automatic push and following camera stop when a launch is present. Keyframed clips have their own playback mode.

From the command line, aim at a world point in metres. The launch time is an integer tick at 120 Hz.

```sh
shaker create countertop -o base.shaker
shaker shoot base.shaker --target 0.32,1.1,0.12 --tick 40 -o hit.shaker
shaker simulate hit.shaker --steps 80 -o after.shaker
```

The default 40 g ball leaves the camera side at tick 40 and strikes the vessel around tick 60. Use `--mass 0.006` for a lighter hit. `--speed` sets the nominal speed in metres per second. The solver adds lift for gravity. Replay the authored file to seek to another tick. The simulated file contains a pose, with future balls absent.

In Swift, use `Launch.aimed(from:at:speed:gravity:)` to calculate velocity for a stationary target and `.launched(velocity:atTick:)` to record the throw. A delayed body enters the world at the chosen tick and takes its first step immediately afterward. The simulation skips the body before then. Tools that inspect the raw document see the full list of authored objects.

## Three strikes

In Studio, choose **Open → Impacts**. Scrub to 0.25 s, 0.45 s and 0.67 s. Each brass ball adds damage to the vase. The timeline shows remaining health and the third strike breaks it. Return to the start and raise Health from 52 to 100 to survive the volley.

The balls use `.physical(mass: 0.12).launched(velocity: [0, lift, -2])`. Velocity is in world metres per second and applies once when the simulation starts. To inspect the same experiment headlessly, use a fresh scene for each run.

```sh
shaker create impacts -o study.shaker
shaker simulate study.shaker --steps 54 -o cracked.shaker
shaker simulate study.shaker --steps 80 -o fragments.shaker
```

## Limits

The solver handles root-level rigid bodies and the horizontal top faces of axis-aligned static boxes. It resolves at most one moving pair per body per step. Rotation of a tip follows a chord for that step, and box sweeps use the starting orientation. The solver approximates inertia with a scalar. Stacks, static side walls and contacts between sibling fragments are outside its scope. Only parametric vases fracture. Cracks are drawn on the surface and scattering is approximate.
