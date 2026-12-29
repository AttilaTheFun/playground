# Import Furniture

Add the Furniture, ShakerScene and ShakerMaterials products from the Shaker Swift package to a Swift target. The package contains original procedural designs. Dimensions are in metres. Furniture rests on the XZ plane with positive Y up, and seating faces positive Z.

```swift
import Furniture
import ShakerScene
import ShakerMaterials

let readingCorner = Scene("Reading corner") {
    Chair(timber: .walnut, upholstery: .cognac)
    FloorLamp().positioned([-0.7, 0, -0.2])
    CoffeeTable().positioned([0.2, 0, 0.94])
}
```

The constructors keep the upholstery, trim and frame distinct. A modifier on the whole chair deliberately repaints every part. To make a wooden study, use `Chair().oak().varnished().scratched().dusty()`. Use `.identified("guest")` on the second chair when both share a parent. Every child can be selected independently by a stable path, such as `guest/seat`.

Sofa, Cushion, FloorLamp and CoffeeTable follow the same model. `FloorLamp(lit: false)` removes the point light and makes the fabric non-emissive. The lamp's stand, pleats and trim remain in place.

## Sunday afternoon

The ShakerExamples product combines the furniture with a flatwoven rug, ceramics, plants, a west window and a listening corner. The wall print, landscape, book covers, record sleeves and all other geometry are original, generated in Swift. No external models or textures are required.

```swift
import ShakerExamples

var room = LivingRoom.scene()
try room.edit("seating/chair") { chair in
    chair.transform.position.x = -1.9
}
```

Use the [headless tools](automation.md) to save a copy, inspect the seat and render the whole room.

```sh
shaker create livingRoom -o Sunday.shaker
shaker validate Sunday.shaker --closed
shaker inspect Sunday.shaker --path seating/chair/seat --geometry
shaker render Sunday.shaker --width 960 --height 540 --samples 12 -o Sunday.png
shaker export Sunday.shaker -o Sunday.glb
```

The built-in camera is composed for a 16:9 frame. For the longer indirect lighting render, use `--bounces 1 --exposure 0.775 --samples 288`.

## Browse a library

In the wide Studio layout, choose **Open → Atelier** and then **Library**. Select a model and finish, choose **Place**, and click the floor. Click an asset root in the hierarchy to change its finish. Edited materials on its children stay in place. Use the move handles or rotate the whole group. Undo and redo include insertion and restyling.

The same components are available to agents. The catalog includes a Swift expression for each style, the bounds of the original model, and its mesh and triangle counts. Coordinates are world metres and yaw is in degrees.

```sh
shaker catalog
shaker create atelier -o room.shaker
shaker place room.shaker Furniture.Chair --id lounge --yaw 24 --at=-0.48,0,0 -o chair.shaker
shaker restyle chair.shaker --path lounge --style flax -o flax.shaker
shaker place flax.shaker Furniture.FloorLamp --at=0.33,0,-0.4 -o pair.shaker
shaker export pair.shaker -o pair.glb
```

Placement centres the model's footprint on the chosen point and puts the lowest vertex at the surface height. It leaves the component's own pivot in place. The document contains ordinary nodes plus a reference to the originating symbol and style. Opening it requires no package code. Changing styles requires the package and uses each part's local ID to match it to the previous style.

## Register another package

```swift
import ShakerScene
import Furniture

let deskChair = ModelAsset(
    "StudioProps", "DeskChair", title: "Reading chair",
    defaultStyle: .init("cream", "Cream", "Chair(upholstery: .flax)") {
        Chair(upholstery: .flax)
    },
    alternatives: [
        .init("green", "Green", "Chair(upholstery: .spruce)") {
            Chair(upholstery: .spruce)
        }
    ])
let models = try ModelLibrary(FurnitureLibrary.assets + [deskChair])
let readingChair = try models.asset("StudioProps.DeskChair").instance(style: "green")
```

Register factories explicitly in the host's Swift code. An application can supply its own library to `Catalog.describe` and `Catalog.place` from ShakerAutomation. Style variants should change materials while keeping geometry, lights and local IDs the same. Swift expressions are for display and code generation. Shaker never evaluates a project-supplied factory.
