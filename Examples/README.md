# Examples

Open this directory in Shaker and choose a product to explore its sources.
**All files** includes tests, individual example manifests and other Swift
sources in this directory. Snowshift still runs inside Shaker.

The combined package uses the Shaker checkout one directory up. With Swift
6.2 or newer, run these commands from this directory in a trusted checkout.

- On macOS 14 or later, `swift run Slalom` launches the game using SwiftUI.
- On Linux or macOS, `echo '{"output":"Room.shaker"}' | swift run ReadingRoom`
  writes a new scene document. Use a fresh output name each time.

[Slalom](Slalom/README.md) and [Reading Room](ReadingRoom/README.md) also
work as individual packages. The combined package points at the same sources.

From the repository root, run `shaker project Examples --product Slalom`
to inspect the game. To compare the editor’s product filters with SwiftPM,
run `python3 tests/e2e/package_products.py /path/to/shaker`. This comparison
executes the checked-in manifest through SwiftPM.

### Examples in the app

On macOS, iOS and Linux, choose **Examples** in Projects to browse the
installed package. The product menu filters the files for Slalom or
ReadingRoom. Opening the package does not run its manifest or fetch packages.
The app copies the Swift files once to `BundledProjects/Examples` in its
library. The installed manifest uses Shaker 0.68.1 from GitHub so the
package can leave the checkout. Building it with SwiftPM may need a network
connection the first time.

Updates leave your files alone. Deleting Examples also deletes any edits
and extra files inside it. It stays deleted after relaunch. Existing
standalone projects are separate and keep their own edits.
