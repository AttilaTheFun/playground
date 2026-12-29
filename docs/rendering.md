# Rendering a Shaker scene

`ShakerRendering.Frame` flattens visible scene nodes into instances and lights. A `MeshCache` can follow one viewport across edits. Instances with the same geometry and subdivision level share tessellation. Paths identify the source objects. Matrices preserve a rotated child under a nonuniform scale.

```swift
import Foundation
import ShakerExamples
import ShakerRendering
import ShakerOffline

var world = try Countertop.preview()
for _ in 0..<90 { try world.step() }
let frame = try Frame(world.scene)
let camera = Countertop.camera(tick: world.tick)
let options = RenderOptions(width: 960, height: 540, samples: 8, bounces: 0)
let renderer = try Renderer(frame, options: options)
let image = try await renderer.render(camera: camera)
try image.png().write(to: URL(fileURLWithPath: "impact.png"))
```

The sample uses the [physics and fracture systems](dynamics.md). The camera tracks a particular impulse and geometry. Use the scene camera for a fixed view. Geometry, materials and lighting in the example are all generated in Swift.

## Picking

```swift
let ray = camera.ray(at: [0.5, 0.5], aspect: 16.0 / 9.0)
if let hit = renderer.index.firstHit(ray) {
    print(frame.objects[hit.index].path, hit.position, hit.uv)
}
```

Viewport coordinates run from zero at the top left to one at the bottom right. The index uses a hierarchy of bounding boxes over world-space triangles. Rebuild the index when geometry or transforms change. A camera move can reuse it.

## Offline images

The CPU renderer samples point and directional lights, a GGX specular term, procedural finishes, the sky and soft shadows. At zero bounces it estimates ambient light and reflections from the sky. Extra bounces trace diffuse or rough mirror rays through the scene. This is an experimental approximation. Rough reflections use a broadened mirror direction, transparent layers transmit straight through when a bounce remains, and shadow rays treat geometry as opaque.

The same seed and scene give identical pixels across worker counts on the same build. Higher samples reduce grain. The PNG writer outputs 8-bit sRGB with uncompressed DEFLATE blocks.

### Depth of field

The offline camera defaults to a pinhole. Set `camera.apertureRadius` in metres to sample a circular lens, for example 0.001 for a 2 mm opening. The focal plane passes through the target unless `camera.focusDistance` specifies a positive distance along the optical axis. Use several samples per pixel. The Metal viewport and glTF camera use the pinhole projection.

## Environment lighting

Choose **Softboxes** in the Studio inspector to light the object with a warm rectangular panel and a cool rim. **Load HDR** reads a 2∶1 Radiance panorama. Rotation changes the incident direction. Intensity multiplies linear radiance. Clear lighting restores the built-in sky, and undo restores the previous map. You can also author an environment in Swift.

```swift
import ShakerScene

var scene = world.scene
scene.environment = try .softboxes(yaw: .pi / 6, intensity: 0.7)
let panorama = try Data(contentsOf: URL(fileURLWithPath: "workshop.hdr"))
scene.environment = try EnvironmentMap(hdr: panorama)
```

The panorama center faces +Z. Positive yaw turns it toward +X. Swift takes radians, the inspector and CLI take degrees. A directional closure can generate a map with `try EnvironmentMap { d in d.y > 0 ? [1, 1.2, 2] : [0.25, 0.2, 0.15] }`.

The importer reads RGBE files with a `-Y height +X width` layout, literal pixels, legacy repeated pixels or per-channel run-length encoding. It accepts up to 8192 × 4096 pixels and 64 MiB. The project embeds a reduced 256 × 128 RGBE map. Keep your original for future edits. The Metal and offline shaders share filtered reflection levels and a 16 × 8 cosine-weighted diffuse map. Rough reflections interpolate between levels. Metal keeps the editor backdrop, while offline rays that miss the scene show the panorama. Environment maps stay in the Shaker project when exporting glTF.

The Metal viewport caches a 1536 × 1536 depth map for the first directional light among its four lights. Camera movement reuses that map. Point-light shadows and finite light sizes use the offline renderer.

## Offline path tracing

Use `RenderOptions(pathTrace: true)` or pass `--path-trace` to `render` and `sequence`. For example, to light a still from the scene’s lamps, sky and emissive meshes with two secondary rays per primary path, run

```sh
shaker render Sunday.shaker --path-trace --samples 64 --bounces 2 --width 960 --height 540 -o room.png
```

Add a luminous panel to a Swift scene with

```swift
Node("softbox", geometry: .box(size: [1.2, 0.02, 0.8]),
     material: Material("Warm light", .zero, emission: [8, 6.4, 4.2]))
    .positioned([0, 2.5, 0])
```

Each hit samples an emitting triangle weighted by area and luminance, evaluates the analytic lamps, and, if there is another bounce, samples a mixture of diffuse and visible GGX reflections. Multiple importance sampling combines the direct triangle sample with paths that hit the same emitter. Emission is two-sided. At zero bounces only directly visible emitters, direct mesh lighting and lamps contribute to surfaces. An environment map needs at least one bounce to illuminate a surface. Bright, small regions in an environment can be noisy.

Opacity acts as coverage, including on shadow rays. Each surface of a closed transparent mesh attenuates the ray. Transmission is straight, with a limit of 16 successive skipped surfaces. Glass refraction, caustics and participating media are outside this model. The faster preview remains available with the default options.
