# Installed Mac workshop check

Stage the installed `Shaker.app`, a trusted Creative Workshop ZIP, `tools/proof/ProjectStartup.swift` and `tests/e2e/mac_workshop.swift` in a disposable, English-language Mac desktop session with Xcode. Run the following from the staged checkout. Adjust the workshop version in the fixture path to match the archive.

```sh
scratch=$(mktemp -d /tmp/shaker-workshop.XXXXXXXX)
ditto -x -k CreativeWorkshop.zip "$scratch/input"
fixture="$scratch/input/CreativeWorkshop-4/ContentOnly.shaker"
xcrun swiftc -parse-as-library tools/proof/ProjectStartup.swift tests/e2e/mac_workshop.swift -o "$scratch/mac-workshop"
"$scratch/mac-workshop" --open /Applications/Shaker.app "$fixture" "$scratch/open"
cat "$scratch/open/steps.log"
```

A fresh content-only Creative Album also works as the fixture. Each invocation takes a new results directory. The helper copies the fixture into a temporary home and opens that copy with the specified application through Launch Services. It checks the application's per-launch receipt for the opened package, checks that the bundled Examples installed and compares every package file with the input before and after closing the app. Keep `startup.json` and `steps.log` for the launch evidence.

## Visual editing

Run this separate check only on a runner with existing Accessibility access.

```sh
"$scratch/mac-workshop" --ax /Applications/Shaker.app "$fixture" "$scratch/visual"
cat "$scratch/visual/steps.log"
cmp "$scratch/visual/01-created.swift" "$scratch/visual/03-restored.swift"
```

The helper fails before launch if Accessibility is unavailable. It never requests access, posts keyboard events or captures the screen. It presses New Media in the gallery, creates a gradient named High Tide, swaps the endpoints and presses Undo in the visual editor. At each step it compares the complete saved Swift recipe against the expected bytes and checks that all other package files, including the original BMP and WAV, remain unchanged. Keep all three `.swift` snapshots with the receipt and log.

`--open` covers launch only. `--check-fixture "$fixture"` checks only the fixture and a temporary copy, including on Linux. Neither mode verifies visual editing.
