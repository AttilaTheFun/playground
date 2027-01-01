# Mac editor controls

Use a graphical macOS session with Xcode. The test runs in its own app,
using the app’s SwiftUI package sidebar and native source editor. It
requires no Accessibility grant or Isomer hub. The driver is linked to
the test host only.

```sh
bazel test --test_output=errors //tests/e2e/mac_headful:editor_controls
```

The test opens 2048 from the installed Examples package, switches to
Date Planner and checks the product and source buffer in Files and Content.
Starting in the source editor, it invokes the enabled menu commands for
Shift-Command-J and Shift-Command-O by their key equivalents. Arrow and
Return events go to the active AppKit responder. It checks focus while
navigating files, folders, projects and dependency entries, including the
first arrow key after confirming a Quick Open result. This pass never runs
a project or requests a preview.

The same test opens a disposable Creative Album in its own profile. It
analyzes the bundled WAV, cancels, then accepts a new analysis. It verifies
the generated Swift, effects, Undo and Redo on disk and checks that the
original WAV and resource directory are unchanged. It never starts playback.

It opens a fresh Slide Deck project from Content and duplicates
the second slide in the Presentation window. It checks the image, PowerPoint
and PDF controls without opening a system dialog, presents the slides and
checks that Undo and Redo restore the exact Swift source on disk.

## Cross-built host and XCTest

On a Linux builder with the project's Apple cross-toolchain available, build
both artifacts in the same configuration.

```sh
bazel build -c opt --config=apple_on_linux --macos_cpus=arm64 \
  //tests/e2e/mac_headful:EditorControlHost \
  //tests/e2e/mac_headful:editor_controls
```

On an Apple silicon Mac with compatible Xcode, place the resulting
`tests/e2e/mac_headful/EditorControlHost.zip` and `editor_controls.zip`
from the Bazel output tree beside `run_prebuilt.swift`. Use only your own
test build. These archives contain executable test code.

```sh
swift run_prebuilt.swift EditorControlHost.zip editor_controls.zip
```

The helper is also available as `//tests/e2e/mac_headful:run_prebuilt` on a Mac.
It runs Xcode’s test-without-building action. It follows the
pinned rules_apple Mac runner's distinction between macOS 26 and earlier
systems. Both paths put the host app inside a fresh temporary directory,
set the test process’s home and temporary paths there before launch and
disable driver connections. The host refuses to start when the paths
disagree, an earlier project library exists, or Shaker launch overrides
are present.

## Check one command

Both commands below explicitly authorize a native build and run. Native code
can access files and the network as the test process. A disposable profile
isolates the editor's state only. Use a disposable Mac account with Xcode
selected. The default invocation above only navigates Examples.

For an offline edit, build and run, use the runner's built-in two-target
Swift package. Its command adds three amounts using a local library.
It has no external packages and should print `Total 42`.

```sh
swift run_prebuilt.swift EditorControlHost.zip editor_controls.zip --check-local-command
```

For a trusted local Git repository or bundle, specify a full commit ID,
the executable product, its package-relative entry source, and the unique
start of a statement in its main function. The anchor starts at the first
non-whitespace character on its line. Supply one or more expected output
fragments. The command must exit on its own without arguments.

```sh
swift run_prebuilt.swift EditorControlHost.zip editor_controls.zip \
  --trust-checkout "$checkout" "$commit" Receipt Sources/Receipt/App.swift \
  'print("Total"' --expect 'Total 42'
```

Add `--release URL VERSION` for each direct release used by that product.
Only opt in if you trust the entire dependency tree. The runner clones
locally into a new `Checkout.shaker`, checks its revision and leaves the
original working directory alone. SwiftPM may download and run the
approved releases and their transitive dependencies after review.
Projects requiring local package grants or compiler macros are unsupported.

The test opens the disposable document through the editor's document queue,
selects its product in Content, verifies the picker and editor buffer, then
inserts a unique print statement through AppKit text input. It waits for
autosave and validates the saved file and release list in a fresh build plan.
It presses Run and checks the product, project path and releases in the
visible trust panel before approving once. Success requires status zero,
the unique marker and all expected output in the run window. The runner
prints a JSON receipt with the first 4096 characters from the marker onward.
Use public sample data for commands whose logs will be shared.
