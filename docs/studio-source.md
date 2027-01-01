# Editing Swift models in 3D Studio

Studio can preview ordinary ShakerScene constructors and models declared with
ShakerEditor. A change writes one value into the current Swift draft. The host
owns undo and saving. Camera movement and selection leave the Swift files alone.

## Ordinary Swift scenes

Use literal dimensions in a scene builder. This works with existing ShakerScene
packages, including ones that predate the editor macros.

```swift
import ShakerScene

let display = Scene("Shelf") {
    Node("block", geometry: .box(size: [1, 0.1, 1]), material: .oak)
    Vase(height: 0.42, base: 0.09, neck: 0.05).positioned([0, 0.05, 0])
}
```

Studio reads `Vase` and named `Node` calls with `.box`, `.sphere`, `.cylinder` or
`.torus` geometry. Use `.positioned([x, y, z])`, `.scaled(factor)` or
`.scaled([sx, sy, sz])`, and `.rotated(radians, around: [1, 0, 0])` with a positive
coordinate axis. Each rotation axis can appear once. A new transform inserts a
modifier on a supported scene object. Existing literal edits preserve comments
and unrelated modifiers.

For a material local to one object, use an inline constructor such as
`.material(Material("Glaze", [0.1, 0.6, 0.4], roughness: 0.2))`. Studio
exposes the literal RGB channels, roughness and metallic values. Named
material constants can be shared across the scene and stay read-only.
The literal parameters of `.physical(mass:bounce:friction:)` and
`.destructible(energy:pieces:)` control the next simulation. Static
box colliders stay aligned with the coordinate axes.

The viewport shows static geometry under studio lighting. It skips objects it
cannot resolve, including computed dimensions and dynamic transforms. It does
not run Swift, expand loops, simulate physics or reproduce custom materials.
Run the project to see those effects.

## Name a scene or assembly

Use a file-scope editor declaration to give a static scene factory or
computed model property a name in Editors. For example, a separate
authoring module can reference a public model in an imported module.

```swift
import Gallery
import ShakerEditor

#Editor("Exhibition") { Exhibit.scene() }
#Editor("Bookshelf") { Exhibit.shelf }
```

Declare `static func scene() -> Scene` and `static var shelf: Node` on
`Exhibit`. Give each assembly its own computed property so the viewport
uses its local coordinates. Studio follows simple type and member names in
`Sources/<Module>` and falls back to the filename for ambiguous references.
It writes changes into the original constructor in the model file.
The [sample authoring file](../Examples/Sources/SceneEditors/Scenes.swift)
uses the same models as the apps’ SwiftUI previews.

To include procedural parts around a model, an author can export a
[saved assembly pose](../tools/studio_context/README.md). Studio draws these
parts in orange in wireframe and identifies them as read-only on click.
**Hide context** isolates the editable objects. Changes to supported literals
update the model. A renamed declaration or a change to a helper invalidates
the saved pose. Run the original app for animation and simulation.

## A custom model

For a target with the ShakerEditor product, declare numeric fields for the
controls you want. Put the struct and the site at file scope anywhere in that
target. An editable string named `shape` selects geometry. A type called
`Box`, `Vase`, `Sphere`, `Cylinder` or `Torus` can omit that field.

```swift
import ShakerEditor

@Editable struct Bead {
    @Editable(value: "sphere") var shape: String
    @Editable(value: 0.2, range: 0.01...1) var radius: Float
    @Editable(value: 0, range: -2...2) var x: Float
}
```

```swift
import ShakerEditor

#Editor("Glass bead") { Bead(shape: "sphere", radius: 0.35, x: 0) }
```

Use an explicit argument for each property in a multi-field site. This keeps
the site compatible with Swift toolchains that check the factory before loading
the generated initializer. Studio edits the site's overrides. Other instances
retain their values.

| Shape | Dimension fields |
| --- | --- |
| `box` | `width`, `height`, `depth`, `bevel`, `steps` |
| `sphere` | `radius`, `segments`, `rings` |
| `cylinder` | `radius`, `height`, `segments` |
| `torus` | `radius`, `tube`, `segments`, `sides` |
| `vase` | `height`, `base`, `neck`, `bulge`, `wall`, `segments` |

Use integers for mesh counts. All shapes accept `x`, `y`, `z`, `rotationX`,
`rotationY`, `rotationZ` in radians, and a uniform `scale` or separate `scaleX`,
`scaleY`, `scaleZ`. Material fields `red`, `green`, `blue`, `roughness` and
`metallic` take values from 0 to 1.

## Working in the viewport

Click a surface to select it or pick an object from the inspector menu.
Selecting a different part preserves the current camera. Use **F** to focus on
it, **A** to frame the whole assembly, **1** for the front view and **H** to
restore the opening view. Use **O** to orbit, **P** to pan, the **−** and
**+** buttons to zoom, and **W** to switch between shaded and wireframe views.

Press **G** for move, **R** for rotate or **S** for scale. Choose **X**, **Y** or
**Z**, then drag along the colored axis. Release to commit one change. The
inspector sliders also commit on release. Press **O** to return to navigation.
