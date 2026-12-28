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
