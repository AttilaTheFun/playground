# Shaker Studio

Studio is a development app for editing 3D scenes. Playground keeps its own targets, saved projects, settings and release packages.

## Run locally

```sh
bazel build -c opt //studio:web_site
python3 -m http.server 8200 --bind 127.0.0.1 --directory "$(bazel info bazel-bin)/studio/web_site"
```

Open [localhost](http://127.0.0.1:8200/). Stop the server with Control-C. On a Mac with Xcode, use `bazel run -c opt //studio:macos` to run the native Metal app. Both share SwiftUI views. The browser uses Isomer and WebGPU. Without a GPU adapter, or with `?viewport=cpu`, a lower-resolution CPU ray tracer fills the same viewport. The two renderers approximate lighting differently. Software playback trades resolution and speed for portability.

## Break and restore the vase

1. Drag in Orbit or Pan. Click an object or a hierarchy row to select it. Focus frames the selection. Reset restores the camera.
2. Pick Move, Rotate or Scale and drag a colored axis. A single undo rolls back that drag. Use the inspector to change the profile or finish.
3. Press Play to apply an impulse to the vase, then scrub over the impact. Start restores the authored scene. Try increasing the mass, raising the breaking energy or removing the destruction component. See [physics limits](dynamics.md).
4. Save writes a local version including the last built profile and its samples. Open replaces the working document and starts fresh undo history. Save before switching. Browser storage belongs to this site and can be cleared. The native app writes under Application Support/Shaker Studio.

The layout puts the viewport first. At 970 points the hierarchy and inspector fit side by side. Below 720 points use a wider window to access the inspector and local versions.

## Profile function

The Swift pane shows the current source. Editing it requires an optional host compiler supplied separately. The standard build can edit parameters and simulate without a compiler. A saved custom profile opens with its sampled radii and read-only shape controls when a compiler is unavailable.

A development host can serve a compatible worker compiler under `compiler/` and opt in with `?compiler=swift`. Only use a trusted compiler that enforces the entry signature and meters function and loop execution. The module takes four Float arguments in the order shown, returns one Float and imports nothing.

```swift
public func radiusV1(_ t: Float, _ base: Float, _ neck: Float, _ bulge: Float) -> Float {
    base + (neck - base) * t + bulge * 4 * t * (1 - t)
}
```

Change 4 to 8 and choose Build. The default scene's midpoint radius grows from 0.1295 m to 0.1945 m. A subsequent syntax error leaves that shape and the inspector operational. Unbuilt drafts are temporary. See [documents and generation handling](documents.md).
