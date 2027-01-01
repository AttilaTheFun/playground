import FallingVase
import LivingRoom
import PocketWatch
import ShakerEditor

// Shaker reads these declarations without running the apps. Each factory
// points to the scene or model used by the corresponding SwiftUI preview.
#Editor("Falling Vase") { Countertop.scene() }
#Editor("Living Room") { LivingRoom.table }
#Editor("Solstice Print") { LivingRoom.art }
#Editor("Pocket Watch") { PocketWatch.housing }
#Editor("Crown & Bow") { PocketWatch.crown }
#Editor("Midnight Suede") { PocketWatch.backdrop }
