# Saved context for Studio

Studio can show the nearby parts of a Swift model even when the app builds
those parts with loops, helpers or procedural geometry. The author runs the
trusted model once and saves a pose. The host reads JSON without running
Swift. The snapshot supplies read-only context for the editor. The app and
SwiftUI previews still build the live scene.

## Generate the example captures

From the checkout, use the same sources that go into the installed archive.
The tool builds the two Swift models without launching either application.
It reads the source inventory from the package ZIP and writes a fresh directory.

```sh
scratch=$(mktemp -d)
bazel run -c opt //tools/studio_context:export -- --output "$scratch/export"
```

Review each JSON file before copying it into the project at its generated
`Resources` path. That placement opts the corresponding editor into showing
the saved pose. Remove the file to opt out. The test generates each pose
twice, compares its bytes and writes to a new destination.

The JSON stores the resource path, editable model path, package-relative
file inventory, FNV-1a change fingerprints, node IDs, material definitions,
local transforms and geometry parameters. Identical shapes, materials and
transforms share records. For the editable file it stores additional
fingerprints of decimal runs and the surrounding bytes. These fingerprints
detect stale poses and provide no authentication or confidentiality. The
archive omits raw Swift source, executable code and animation timelines.

## Use another SwiftPM project

Copy [StudioCompanion.swift](StudioCompanion.swift) and
[StudioSourceStamp.swift](../../Sources/ShakerWorkspace/StudioSourceStamp.swift) into an authoring or
test target with access to ShakerScene, ShakerMaterials and ShakerGeometry.
Use the app's real model in the test. The exporter needs no editor macros.
[ExampleCapture.swift](ExampleCapture.swift) shows how to build the file map.

For an editor declared as `#Editor("Shelf") { Exhibit.shelf }` with
`Exhibit` in module `Gallery`, use this pattern.

```swift
let data = try StudioCompanion.capture(
    Exhibit.shelf, including: ["brackets", "books"],
    resource: "Resources/Gallery/Studio/Exhibit.shelf.json",
    modelPath: "Sources/Gallery/Exhibit.swift",
    sources: sources
)
```

- Include every Swift file in `Sources/Gallery/` and the file with the editor
  declaration. Keys are the package-relative paths. Include nested directories
  if your module has them.
- Supply a model whose direct children contain both the editable nodes and
  the named companion branches. To include siblings of the editable group,
  pass the parent and set `editableRoot` to the group's ID. That child must
  have the identity transform. All positions are local to the supplied model.
- Choose distinct node IDs. The host validates the saved paths, names,
  geometry types and source inventory. Changing an existing editable literal
  keeps the pose valid. Renames, helper changes and new modifiers require a
  fresh export. Regenerate after changes to external dependencies too.
- Keep the archive below 512 KiB and 1,024 visible companion instances.
  The viewport has an additional 400,000-triangle budget shared with the
  editable model. Oversized or unsupported geometry leaves the source
  model available without the context.

The wireframe uses orange for saved parts. Clicking one shows its path.
The inspector always edits a source-backed object. Hide context to select
a part obscured by the saved pose.
