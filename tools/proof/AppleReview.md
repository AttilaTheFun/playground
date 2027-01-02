# Apple review commands

From the checkout root, build the driver on the disposable Mac that runs
the checks. The response file lists the tool sources and the same ZIP
reader, writer and image dependencies used by Shaker. No SwiftPM resolution
or downloads are needed.

The compact check uses the same booted simulator for a short audio probe.
The probe compiles Shaker’s own player, piano and waveform code. It checks
interruptions, shared session ownership, stereo output and the last view’s
restoration of the original category. On a host with no Core Audio devices
and no default output, it checks the first key through the offline mixer
and verifies that opening an unavailable device fails cleanly. The probe
records its mode in `audio-session.log`. On every other host both playback
clocks must advance. A failed device query stops the check.

```sh
work=$(mktemp -d)
xcrun swiftc @tools/proof/AppleReview.rsp -o "$work/apple-review"
```

With Bazel, build `//tools/proof:apple_review` and launch its executable
from the checkout root. Run the portable unit tests on Linux or macOS.

```sh
bazel test -c opt //tools/proof:apple_review_test //tools/proof:project_startup_test
```

## Mac upgrade and rollback

Use trusted Mac release ZIPs and a disposable macOS guest. The driver
requires the guest's host filesystem marker, the pinned 0.74.1 SHA-256,
both code signatures and both bundle identifiers. It launches only copies
in a private folder, each time with a dedicated home and fresh probe ID.

```sh
"$work/apple-review" upgrade /path/to/previous.zip /path/to/candidate.zip
```

The command opens 0.74.1, edits both old projects, upgrades, checks the
backup against the original bytes, edits the new Examples project and
relaunches. It then rolls back to the previous binary. A synthetic saved
flight in the disposable preference file must survive, as must both
old edits, the backup and the new edit. If the runner cannot confirm that
the app stopped, discard the guest with its temporary folder intact.

## Installed Mac examples

The `gallery PNG` command checks the six visible thumbnails in the first
Mac window. It returns a JSON Boolean. The capture waits up to 45 seconds
for all six images to replace the grey placeholders. Each staged example
uses a stable document name inside a fresh temporary directory.

The Mac proof uses the following pair before and after taking pictures.
Keep the original JSON receipt outside the document. The selected module
must be `Game2048` or `Pokedex`. Only the allowlisted files that match the
checkout are staged. The package manifest and editor configuration are
generated locally. These commands do not run the package.

```sh
"$work/apple-review" stage /path/to/Examples.zip Examples "$work/Review.shaker" Game2048 > "$work/original.json"
"$work/apple-review" verify "$work/Review.shaker" < "$work/original.json"
```

## Compact iPhone tests

Use the [compact test instructions](../../tests/e2e/compact/README.md)
for a simulator IPA. The internal `compact --installed UUID RESULTS` form
is reserved for a parent proof process that created its own simulator.
The Swift command checks that the device is booted and named for the
parent process before using it. It stops the test app on exit. The parent
deletes the simulator. The `pictures RESULTS NEW_DIRECTORY` command
validates the named attachments and writes the seven captures, emitting
their names and file identifiers as JSON for the existing review manifest.
