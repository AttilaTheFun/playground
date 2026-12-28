# Scene documents and animation

`ShakerDocument.Document` stores a parametric scene, an optional animation and Swift sources. The version 1 JSON format is experimental. Opening a file checks its version, paths, scene, animation targets and meshes. Source text remains inert until the user chooses to compile it.

```swift
import ShakerScene
import ShakerAnimation
import ShakerDocument

let scene = Scene("Throwing study") { Vase().oak().varnished() }
let clip = Clip("Growing", duration: 2, tracks: [
    Track("vase", .property("geometry.height"), [.init(0, 0.25), .init(2, 0.5)],
          interpolation: .smooth),
    Track("vase", .rotation(axis: [0, 1, 0]), [.init(0, 0), .init(2, 4 * .pi)])
])
var editor = try Editor(Document(scene, animation: clip))
try editor.select("vase")
for field in editor.selected?.properties ?? [] {
    print(field.id, field.value, field.minimum, field.maximum, field.unit)
}
try editor.apply([.set(path: "vase", field: "geometry.bulge", value: 0.08)])
let data = try editor.document.encoded()
let halfway = try Document.read(data).pose(at: 1)
editor.undo()
editor.redo()
```

Times are seconds. A clip samples each track against the original pose, so scrubbing backwards and jumping directly to a time agree. Tracks clamp to their first and last keys. Choose hold for discrete properties, linear for constant angular speed, and smooth for ease in and out. A rotation adds a local axis-angle in radians to the authored orientation. It retains turns beyond a full revolution. A clip permits one rotation and one track per scalar field per node.

A batch of edits succeeds together or leaves the document, revision and undo history unchanged. For a drag, reuse a group identifier until calling `endGesture()`. An undo restores selection. The revision still advances so a pending preview built before the undo can be discarded. The file stores the current document. Selection, revision, pending work and the undo stack belong to the editor session.
