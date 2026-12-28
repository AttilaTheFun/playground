# Headless Shaker

Build `//:shaker` with Bazel or use `swift build -c release --product shaker`. The commands below use the resulting executable on PATH. Run `shaker --help` to see the commands and `shaker render --help` for image controls. Standard output carries JSON. Command errors go to standard error with a nonzero exit status. No command executes a document's source files.

## Reproduce the falling vase

```sh
shaker create countertop -o start.shaker
shaker validate start.shaker
shaker inspect start.shaker --path vase --geometry
shaker render start.shaker --focus vase --isolate --angles 4 -o study.png
shaker simulate start.shaker --push vase --steps 120 -o after.shaker
shaker export after.shaker -o fragments.glb
```

Save this array as `mass.json` to change the rigid body from 0.65 kg to 10 kg.

```json
[
  {"set":{"path":"vase","field":"system.Physics.RigidBody.mass","value":10}}
]
```

```sh
shaker edit start.shaker --edits mass.json -o heavy.shaker
shaker simulate heavy.shaker --push vase --steps 120 -o steady.shaker
```

The original vessel hits the floor and breaks. The heavier one stays on the counter under the same impulse. Each step is 1/120 second. A simulation outputs a still with the authored camera, omits the clip, and prints contact events with energy in joules. See [dynamics](dynamics.md) for supported collisions.

## Agent contract

* Use `create blank` for an empty scene or `create vase` for a lit object study. Try `create livingRoom` for a [furnished interior](furniture.md) and `create watch` for the [animated pocket watch](meridian.md). Files are UTF-8 JSON. See [documents](documents.md). An input path or edit batch of `-` reads standard input. An existing output requires `--overwrite`.
* `inspect` lists stable selection paths, local transforms, property identifiers, values, ranges, units, steps and system types. The optional geometry report includes local bounds, welded edge counts, area and signed volume. World bounds refer to the visible pose. `validate --closed` also checks hidden meshes. The edge checks cannot rule out self-intersections.
* `edit` takes an ordered array of ShakerDocument.Edit values. An invalid operation fails the batch before writing. Inspect a scene first to discover its editable properties. Editing a saved procedural profile requires its live compiler.
* `render` writes PNGs. Multiple angles append a zero-based suffix such as `-000.png`. Focus a subtree and use `--isolate` to hide other geometry while retaining the lights. Use `--bounces 1` with higher sample counts for indirect light. See [rendering](rendering.md).
* `export` includes supported animation or bakes a single pose with `--time` in seconds. See [glTF](gltf.md).

A Swift client can use the same code via ShakerAutomation's Template, Inspection, Preview and Simulation, together with ShakerDocument.Editor and ShakerGLTF.GLTF.
