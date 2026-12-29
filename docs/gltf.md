# Sharing a scene

Use the ShakerGLTF Swift product to make a self-contained binary [glTF 2.0](https://registry.khronos.org/glTF/specs/2.0/glTF-2.0.html) file. No engine, window or GPU is necessary.

```swift
import Foundation
import ShakerScene
import ShakerAnimation
import ShakerGLTF

let study = Scene("Turntable") {
    Vase().steel().wet()
}
let spin = Track("vase", .rotation(axis: [0, 1, 0]), [
    Keyframe(0, 0), Keyframe(2, Float.pi * 2)
])
let clip = Clip("Turn", duration: 2, tracks: [spin])
try GLTF.binary(study, animation: clip).write(to: URL(fileURLWithPath: "Turntable.glb"))
```

The scene uses metres, right-handed coordinates and Y up. Each visible node has its local translation, quaternion and scale, including reflected children. Names can repeat. Use `extras.shakerPath` to match a node to the authoring hierarchy. Repeated objects share mesh buffers. A perspective camera is included unless you pass `includeCamera: false`. Viewers that support [punctual lights](https://github.com/KhronosGroup/glTF/tree/main/extensions/2.0/Khronos/KHR_lights_punctual) can also use the point and sun lights.

## What travels

* Triangle positions, normals, UVs, indices and metallic-roughness materials. Pattern and finish colors are sampled at vertices, so a flat panel with four corners cannot carry fine grain. The material carries the peak red, green and blue values across all meshes sharing it. Multiplying by the normalized vertex colors restores each sample. Readers that ignore vertex colors show the material tint without the pattern. Roughness and metallic factors use a representative sample. Emission is clamped to the base format. Area-light softness, environmental lighting and editor controls stay in Shaker.
* Local position, scale and rotation tracks. Turns are split into shorter arcs to retain full revolutions. Smooth curves become linear segments. Stepped and continuous axes sharing a single translation or scale channel must be exported separately or baked to a pose.
* To capture procedural changes, pass `try clip.pose(study, at: time)` as the scene without the clip. For a physics still use `world.scene`. The exporter rejects unsupported tracks and hidden targets. A GLB has the resolved shape and transforms. Keep the Shaker document for source, physics, inspector parameters and subsequent edits.

## Bake a physics take

In Studio, choose **Export → Physics GLB** to capture two seconds from the current camera. The simulation restarts from the authored scene. The falling vase study applies its automatic push unless you have added a projectile. The camera stays fixed throughout the exported take.

```sh
shaker create impacts -o three-strikes.shaker
shaker export three-strikes.shaker --physics-steps 240 -o three-strikes.glb

shaker create countertop -o counter.shaker
shaker export counter.shaker --physics-steps 240 --push vase -o fall.glb
```

Physics advances at 120 Hz. The CLI accepts 1 through 72,000 steps and the recording has a budget of two million visible node samples. The exporter stores positions and unit quaternions with linear interpolation. It switches scale between zero and the original size with STEP keys so a crack appears at contact, or a vase disappears and its fragments appear together. A reader that discards zero-scale objects during import will lose later arrivals.

Use `GLTF.baked(initial, steps: count) { ... }` with an independent simulation by returning the next scene from the closure. Interactive hosts can append one scene at a time to `GLTF.Recording` and call `binary()` at the end. Each visible path has one continuous lifetime and fixed geometry, material, scale and light settings. Give replacement parts new IDs. Omit the camera for a moving view. A static recording with no motion or visibility changes returns an error.
