# Compact iPhone package tests

On a Mac with Xcode and an iPhone simulator runtime, pass a Shaker **simulator**
IPA containing the bundled Examples and embedded simulator compiler, and a new results directory.
Run these commands from the checkout root. The Swift helper needs no package resolution.

```sh
work=$(mktemp -d)
xcrun swiftc @tools/proof/AppleReview.rsp -o "$work/apple-review"
"$work/apple-review" compact /path/to/Shaker.ipa "$work/results"
"$work/apple-review" pictures "$work/results" "$work/pictures"
```

Alternatively run the [mobile checks](../Mobile.md) with
`bazel run //tests/e2e:mobile -- ios --ipa /path/to/Shaker.ipa`.
Without an archive the driver builds the simulator target using the staged
simulator toolchain. With `--review DIR` it keeps the Xcode results in
`DIR/ios-compact`.

The runner creates an iPhone 17 by default. Set `PROOF_IOS_DEVICE` to another
compact iPhone model or `PROOF_IOS_RUNTIME` to a specific installed iOS version
such as `27.2`. Use an English simulator. The runner installs the IPA and builds
the UI test and its empty Xcode host in a temporary directory. The test launches
`com.LoganShire.Shaker` directly. The simulator and temporary directory are
removed on exit.

The test opens Falling Vase through Content, checks Studio controls in both
orientations, and changes the height through exact entry. It compares the full
Swift source before and after the edit, reopens Studio through Open With, and
checks Undo, Redo and Undo again. The final source must match the original.

The test also uses Choose Product to launch 2048 and Pokédex. A second test
creates a package, builds its library, runs its command with interactive
input and opens its app. Both the command and app read a library resource.

A third test creates a Creative Album in the same simulator. It opens
Daybreak, waits for Live Trace to report paths and commands, then cancels.
It opens Chime and checks that Play, the playhead, Record and the first
white key each have their own accessibility identifier, even on a host
without audio output. On a host with audio output the first
Play must move the playhead and the first white key must record a single note.
If Core Audio reports both zero devices and no default output, the test checks
the keyboard's explanation and disabled Record button. On those hosts the
probe checks the session and mixer offline. Playback remains unverified.
An error reading either host property fails the check.

It then analyzes Chime, checks the visible waveform percentage and cancels.
Both previews use the template's own resources.

The previous `E2E_2048_ONLY` and `E2E_WEBVIEW_BENCH` modes required the
retired single-file projects in the sidebar. The new checks verify package
launch and guest content. They do not measure WebView placement or compare
layout across engines.

Review `build.log`, `summary.json` and the screenshots and accessibility trees
in `shots/`. Attachments 01–04 cover Projects, Content, Studio and Swift source.
Attachments 05–10 show wireframe, landscape, the edit and the restoration.
Attachments 11–16 cover the new package, 17–18 show 2048 and Pokédex,
and 19 shows the app inputs. Attachments 20 and 21 show Live Trace and
sound reconstruction.

The local CI proof runs these same actions against its freshly installed
archive. It lends the test runner its own disposable simulator and keeps
control of deleting it. A personal or pooled simulator is refused. The
proof checks the named screenshots before importing them and then runs
the clean install, relaunch and user-file checks on the same device.
