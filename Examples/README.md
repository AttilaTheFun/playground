# Examples

## In Shaker

On Mac, open a package in the sidebar and select a product in the
toolbar. **Project → Run** (⌘R) opens it in a separate window. On
iPhone and iPad, tap **Run**. You can also browse the **Examples**
package on Linux.

| Package | Product | Try it |
| --- | --- | --- |
| Orbit | `Orbit` | Choose **Begin flight** and jump between worlds. On Mac, use **Start Live Preview** to [change the jump impulse](../docs/mac-agent.md) in `Orbit/Abilities/Gravity.swift`. |
| Examples | `Slalom` | Drag the skier through the gates. The course is in `Sources/Slalom/Course.swift`. |
| Examples | `ReadingRoom` | Adjust the weight, choose **Push vase** and scrub the timeline. The scene is in `Sources/ReadingRoom/Scene.swift`. |

The installed folders are editable Swift packages. Each pins Shaker on
GitHub to the version shipped with the app. Opening a folder never runs
its manifest or downloads dependencies. The Apple apps play the original
examples immediately. Change `gateWidth()` in Slalom’s `Course.swift` and
choose **Run** to build your version as WebAssembly. The inline preview
keeps playing the original and identifies the changed file.

On Mac, Orbit’s `gravityV1` can be replaced live. For other changes to
Orbit or Reading Room, Shaker identifies which changes the built-in game
leaves out. Open the edited package in Xcode or use SwiftPM in its folder.
The first external build may need network access. A draft’s new packages
resolve externally once its release tag is published.

On Mac, Control-click a package and choose **Show in Finder** to locate
your copy. **Remove from Sidebar** keeps the files. Use **File → Examples**
to show the built-ins again. If an upgrade creates a new package beside
an older layout, look for **Examples (Previous)** or **Orbit (Previous)**
to find your earlier edits.

Where the app offers **Delete Examples**, confirming deletes the installed
Examples folder, including edits and files you added. Keep a separate copy
first. The app won’t recreate it automatically at the next launch.

## In a source checkout

[Package.swift](Package.swift) here builds all three executables against
the parent Shaker checkout. This local dependency supports development.
For the live editor walkthrough, use the standalone Orbit package from
Shaker or the browser download.

From this directory in a trusted checkout, use Swift 6.2 or newer.
SwiftPM evaluates the manifest and executes your code.

- On Mac, `swift run Orbit`, `swift run Slalom` and `swift run ReadingRoom`
  open the SwiftUI apps.
- On Linux, `swift run Slalom` plays a deterministic course without a
  display. `swift run Orbit --record Dawn.orbit` records a flight for
  `swift run Orbit --replay Dawn.orbit`.
- On Linux or macOS, `echo '{"output":"Room.shaker"}' | swift run ReadingRoom`
  writes a new scene document. Use a fresh output name each time.

[Slalom](Slalom/README.md) and [Reading Room](ReadingRoom/README.md)
also work as individual packages. See [Orbit](../docs/orbit.md) for
flight controls, recording and replay.

From the repository root, run `shaker project Examples --product Slalom`
to inspect the selected sources. Compare the CLI’s product selections
with SwiftPM using `python3 tests/e2e/package_products.py /path/to/shaker`.
This comparison executes the checked-in manifest through SwiftPM.
