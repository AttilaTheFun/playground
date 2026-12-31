# Mac editor check

Run from the checkout in a disposable, English-language Mac desktop session with a US input source and an ordinary Shaker.app containing the SwiftUI compiler. Use a runner that already has Accessibility and event posting access. The screenshot option also needs Screen Recording permission. Missing access fails the check before Shaker launches. The probe never requests a grant.

```sh
scratch=$(mktemp -d /tmp/shaker-editor-test.XXXXXXXX)
swiftc -parse-as-library tests/e2e/mac_editor.swift -o "$scratch/mac-editor"
"$scratch/mac-editor" --app /Applications/Shaker.app --proof "$scratch/proof" --screenshots
"$scratch/mac-editor" --app /Applications/Shaker.app --proof "$scratch/issues" --issues --screenshots
cat "$scratch/proof/steps.log"
cat "$scratch/issues/steps.log"
```

The proof directory must be new. The driver launches its own process in a disposable home, sends keyboard events to its PID and removes that home on exit. Leave the desktop idle. Only the test window is captured. Omit `--screenshots` to require guest text through Accessibility alone. With screenshots enabled, Vision can also confirm text drawn into a surface. No source string in the test app contains either complete guest label.

The log covers opening the local Postcard package, Open Quickly, revealing the hidden navigator, keyboard editing, Undo and Redo through autosave, and hiding and showing the preview. The companion begins with a pending review. A failed Resume keeps it pending. A successful Resume clears it. Both guests first display **Waiting** and need a Swift task to wake from sleep and update the text. The Sunset preview shows **Evening canvas**. Run opens a second window titled **Postcard** showing **Morning app**. Closing that window must leave the first preview running.

File › Export saves a Swift package ZIP. The driver checks its manifest and both Swift sources and keeps the ZIP with the log. New Project creates a SwiftUI package named My App in another private folder and checks the open source. Both saves require a matching destination in the native save panel. The driver never confirms replacement.

## Recovery checks

The separate `--issues` pass opens a fresh Postcard package. The driver changes the day number in a SwiftUI declaration using native keys. It holds the source lock until it sees the keystroke, then atomically replaces its fixture file as a second writer. This keeps the check independent of autosave debounce timing.

| Evidence | What the driver verifies |
| --- | --- |
| `01-conflict`, `02-kept-copy` | Day 2 stays in the editor while Day 3 is on disk. Save a Copy preserves Day 2 in `Greeting Copy.swift`. |
| `03-review-disk`, `04-reloaded` | Reload from Disk opens Day 3 and leaves the separate copy alone. |
| `05-review-edits`, `06-kept-edits` | Save My Edits commits Day 4. The recovery folder retains the replaced Day 5 file, copied to the proof as `Before Autosave.swift`. |
| `07-save-failed`, `08-auto-retry` | Marking the disposable source read-only prevents Day 6 from overwriting Day 4. Restoring the original permissions lets Shaker save Day 6 automatically, with no Retry command. The final file is `Greeting.swift`. |

The test checks that Show Backup is enabled and reads the matching recovery file in its private home. It leaves Finder alone. The normal pass also captures the sidebar, Open Quickly, Reveal, keyboard edits, Undo and Redo. File menu capture is conditional on macOS assigning a separate menu window to the Shaker process.

Use `"$scratch/mac-editor" --fixture "$scratch/Postcard"` to write just the SwiftPM input for separate compiler checks. This mode has no UI coverage.
