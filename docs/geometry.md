# ShakerGeometry

Use the Swift package from the repository root, or the Bazel target `//:ShakerGeometry`. The library runs headlessly. It has no renderer or application dependency.

```swift
import ShakerGeometry

let profile: [Point2] = [
    [0,0], [0.07,0], [0.095,0.11], [0.04,0.23],
    [0.035,0.23], [0.09,0.11], [0.065,0.005], [0,0.005],
]
let vase = try Mesh.lathe(profile: profile, segments: 64)
let report = vase.inspect()
print(report.triangles, report.closedAndOriented, report.signedVolume)
```

Coordinates use metres, radians and a right-handed Y-up frame. Triangle indices wind counterclockwise when viewed from outside. Transform applies scale, rotation and translation in that order. Reflection reverses winding and nonuniform scale uses the inverse transpose for normals.

- `box(size:bevel:steps:)` rounds edges and corners. The radius must be less than half the shortest dimension.
- `lathe(profile:segments:smooth:)` spins a radius/height section around Y. Traverse the outside upward and the inside downward. A zero radius is valid at either end. Repeat the first point at the end for a closed ring.
- `extrude(_:depth:)` triangulates one simple XY contour and centers it along Z. Remove duplicate endpoints and collinear corners. The contour may be concave.
- `spline(_:steps:)` interpolates an open Catmull–Rom curve. Pass the points to `tube(path:radius:sides:capped:)`. Choose a radius smaller than the local bend radius to avoid folds.
- `subdivided(levels:)` uses Loop subdivision. It smooths edges across coincident positions while interpolating each UV chart independently. The result is limited to two million triangles.

The inspector pairs edges by exact endpoint positions. This joins texture seams and sharp edges. A closed, consistently oriented edge set alone cannot rule out self-intersections. Signed volume is useful for closed surfaces with outward-facing triangles.

Run `swift test` or `bazel test -c opt //:ShakerGeometryTests` for geometry tests.
