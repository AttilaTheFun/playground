# Live functions in the desktop editor

1. On Mac, select the built-in **Orbit**, or use **File → Open…** to open
   a standalone Orbit package with the matching Shaker GitHub URL and
   version. The repository’s `Examples` package uses a local dependency.
   Use the generated standalone package for this check.
2. Open `Orbit/Abilities/Gravity.swift`. Show the preview (⌥⌘Return)
   if hidden. Click **Start Live Preview** and wait for **Live** and
   **Air 0.0**. Simply opening the package must leave the preview stopped.
3. For [agent editing](../../docs/mac-agent.md), choose **Allow Editing &
   Preview** in **Project → MCP Setup…**. Keep one connection to the
   app’s `--mcp` command. With editing-only access, review the autosaved
   edit and press **Apply** in the running preview.
4. Choose **Begin flight**. In `gravityV1`, change `return 0` to
   `return airborne * 4.0`. Look for **Ground 0.0** and **Air 4.0**.
   Press Jump on the ground and again in the air. Try a syntax error,
   then **Edit → Undo**. The previous function keeps running. Shaker
   autosaves even a broken edit, as well as Undo and Redo. Find the
   original under **File → Show Recovery Copies in Finder**.

The product registry in `shared/app/LiveProducts.swift` links the same
`OrbitScreen` as the SwiftPM executable through `//Examples/Orbit:apple_preview`.
Only its registered scalar function reloads. Other product or dependency
changes require rebuilding the linked preview. Shaker reads the opened
package’s literal declarations without evaluating the manifest. The Linux
editor reports sample results for the same function. Its preview does
not include Apple’s Metal view.

FTLS compiles up to 64 KiB of source in an isolated child of Shaker.
The function takes four `Float` arguments and returns one `Float`.
WasmKit checks the module and runs it with no imports and 512 steps per
call. Before replacing the running function, Shaker tests two inputs.

| Sample | Speed | Gravity | Energy | Airborne | Expected result after the edit |
| --- | --- | --- | --- | --- | --- |
| Ground | 5 | 9 | 1 | 0 | 0 m/s |
| Air | 8 | 4 | 1 | 1 | 4 m/s |

Every result must be finite and within −12 to 12 m/s. On a trap or
invalid result during play, the editor reports the error and tries the
previous version within the same 6 ms deadline. A missed deadline or
missing version gives zero impulse.

With a preview grant and the function started, MCP `inspect` on
`Gravity.swift` includes `liveFunction`. Starting the preview can change
the editor attachment. Inspect again to obtain the current revision.
Compare `liveFunction.installedRevision` with the document’s
`revision` before relying on the sample values. A rejected draft includes a
diagnostic alongside the earlier results. On the Mac, `calls` counts actual
gameplay invocations and `lastValue` reports the most recent return value.
Starting a new attachment or installing a new generation clears both.
Validation samples never count as calls. Neither `run` nor `tap` starts
a live product.

## Linux verification

From an integrated checkout with Swift, Xvfb, libX11 and libXtst, run

```bash
bazel test -c opt //:LiveFunctionTests //:ShakerMCPTests
bazel build -c opt --@isomer//drive:headful //linux/shaker_linux_application:shaker_linux_application_bin \
  //Examples/Orbit:mac_project
bin="$(bazel info -c opt --@isomer//drive:headful bazel-bin)"
scratch="$(mktemp -d)"
swiftc -j1 -swift-version 6 -strict-concurrency=complete -warnings-as-errors \
  -parse-as-library tests/e2e/live_product.swift -o "$scratch/live-product-check"
"$scratch/live-product-check" "$bin/linux/shaker_linux_application/shaker_linux_application_bin" \
  --catalog "$bin/Examples/Orbit/OrbitProject.json"
```

The test uses XTest in a fresh display and home. It stages the same Orbit
catalog as the Apple app, opts in through Settings, verifies that opening
the package leaves the function stopped, then clicks **Start Live Preview**.
It sends twelve edits over one stdio connection and checks autosave after
each edit. It also exercises broken Swift, Undo across a file switch and
refusal of a stale revision. It verifies unchanged bytes for every other
file and keeps the Isomer driver offline.

`FTLS` measures source update and Wasm compilation. `Preparation` includes
compilation, worker acquisition, WasmKit validation, both probes and the
return to the editor. `Agent to MCP confirmation` includes all of that plus
transport, event handling and polling for the matching live revision.
These timings exclude display scanout.

## Mac verification

Run from the checkout in a disposable macOS test account with a logged-in
GUI session. Use the ordinary Shaker app and the `OrbitProject.json` built
by `//Examples/Orbit:mac_project` for the same revision. The driver checks
each installed source against that catalog. To check just Gravity.swift,
use `--examples Examples` in place of the catalog argument.

```bash
scratch="$(mktemp -d)"
catalog="/Applications/Shaker.app/Contents/Resources/OrbitProject.json"
swiftc -j1 -swift-version 6 -parse-as-library tests/e2e/live_product.swift \
  tests/e2e/live_product_mac.swift -o "$scratch/live-product-mac"
"$scratch/live-product-mac" --app /Applications/Shaker.app \
  --catalog "$catalog" --proof "$scratch/proof"
cat "$scratch/proof/steps.log"
"$scratch/live-product-mac" --app /Applications/Shaker.app \
  --catalog "$catalog" --proof "$scratch/quit" --quit
"$scratch/live-product-mac" --app /Applications/Shaker.app \
  --catalog "$catalog" --proof "$scratch/consent" --consent
"$scratch/live-product-mac" --app /Applications/Shaker.app \
  --catalog "$catalog" --proof "$scratch/samples" --samples
```

The test accepts an app bundle or executable. It gives its own child a
fresh home. The default `--ax` mode compares the installed Swift source
and uses Accessibility to press **Start Live Preview**. It grants
**Allow Editing & Preview** through Settings, begins a flight, sends a
live edit over stdio and checks the surface and airborne return values
on two real Jump presses. A third press checks that a rejected edit left
the previous version running.
Two **Edit → Undo** commands restore the original file on disk. Between
them the AX test browses another file, returns to Gravity and verifies a
fresh agent attachment with unchanged live compilation timings.

With the flight still active, `--ax` chooses **Project → Run** and checks that
Orbit opens a second window and the editor offers **Show Running Orbit**.
Pressing **Stop** beside the live gravity readings must close that window
and detach the evaluator. **Start Live Preview** must restore the game in
the editor, where a Jump reaches a fresh evaluator. The driver then turns
off access in Settings and verifies that the helper refuses to connect.

The test never requests system permissions. The default `--ax` flight test
tries to save four Shaker window captures if already allowed. The `--quit`
and `--consent` tests use text logs and never capture the screen. Use a
new proof directory each run. Exit 1 means a check failed. Exit 2 means
UI control was unavailable and only partial results are recorded.

- With recording and event posting already authorized, append `--visual`
  to use a unique matching button label from the child window and send
  clicks to that process. This uses Apple Vision locally.
- Append `--headless` to check only disabled stdio and the real compiler
  worker. This path requires no GUI. It also runs on Linux when compiled
  with `-D MAC_LIVE_CHECK` and given a Linux Shaker executable.
- `--samples` hides the inline preview, chooses both bundled products and
  exercises **Project → Run** in separate windows. Slalom must miss the
  second gate without input and clear it after a real mouse drag. In
  Reading Room the driver waits for the room image, presses **Push vase**,
  checks the timeline at 135 ticks and resets it. It closes one window,
  stops the other, and verifies that the editor stayed open. This requires
  Accessibility and event posting. It never requests screen capture.
  Set `SHAKER_SAMPLE_HOLD_SECONDS=4` on the driver to pause at Slalom’s
  title and before and after the push for manual captures. The default
  is zero. Values through 15 seconds are accepted.
- `--quit` leaves the preview stopped, edits the source view with
  Accessibility and verifies the autosaved bytes and recovery copy.
  Making the disposable file read-only must prevent a save. Cancel on
  Close or Quit and a failed Save must keep the edit open.
  After restoring permissions, the driver types immediately
  before switching files, quitting and closing a reopened window. Each
  operation must flush the pending edit without a prompt.
- `--consent` starts with a legacy grant in the child’s argument domain
  and checks that MCP stays off. After granting editing only, it starts
  the original preview and saves an agent edit. Switching files and
  disconnecting must leave **Apply** visible and **Air 0.0** unchanged.
  The test uses **File → Examples → Show Examples**, then **Show Orbit**
  in the same submenu. After relaunch and a new preview grant, the saved
  edit must remain idle until **Start Live Preview** produces **Air 4.0**.
  Undo, Redo and a final relaunch verify persistence and revocation.
  This mode requires Accessibility only.

For the separate SwiftUI package, Run window and save-conflict tests,
see [Mac editor check](../e2e/mac_editor.md). The
[packaged app checker](../../tools/signed_check) links the driver to run
`--quit` and `--consent` when Accessibility is available. Otherwise it
runs `--headless` and warns about the missing UI checks. Its
`--require-ax` mode makes missing Accessibility a failure.
