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
