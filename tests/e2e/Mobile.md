# Mobile package checks

Run the Swift driver at the checkout root before handing off a build. It
returns a nonzero status on failure. Pass `android`, `ios`, or both. Without
a platform it runs both. CI's release proof remains a separate check.

## Android

Use only a disposable Waydroid instance or Android emulator already running
in the test container. Set `PROOF_ANDROID_SERIAL` to its explicit adb serial.
The driver refuses `ANDROID_SERIAL` and checks the device properties before
installing or resetting Shaker. It never leases, starts or selects an emulator.
It uses `PROOF_ADB`, the SDK's platform-tools adb or the adb on PATH.

```sh
bazel run //tests/e2e:mobile -- android --apk /path/to/Shaker.apk --review /tmp/new-review
```

Omit `--apk` to build the optimized APK. With a staged APK and Swift 6 on
the test image, the same driver also builds independently of Bazel.

```sh
work=$(mktemp -d)
swiftc @tests/e2e/Mobile.rsp -o "$work/mobile"
"$work/mobile" android --edit-only --apk /path/to/Shaker.apk --review "$work/results"
```

Both modes install the APK and clear Shaker's app data in the disposable
instance. The focused `--edit-only` run opens 2048 through Examples, checks
that source text renders inside the editor, appends a unique Swift comment
with keyboard events, relaunches the app, compares the exact editor text
and runs the game locally.

The full run checks 2048, Living Typography, Hacker News, Meme Creator,
Pokédex, Date Planner, Map Explorer and Slalom in the in-app WebView. It
checks that the local 2048 game survives a swipe, creates and runs a new
SwiftUI package, and repeats the source persistence check with a web run.
The browser pages stay on the device. The check requires the guest's visible
text and a successful startup log, and fails on script or runtime errors.

`--review DIR` saves portrait and landscape snapshots and per-check results
in new `review-android-*` folders. Screenshots include the editor before
and after the relaunch. Video is optional when the Android image lacks a
working recorder. Use `--commit SHA` to identify a staged build when its
commit differs from the checkout. Without it, the review uses HEAD.

The driver never enters an app's private storage. For the separate offline
checks of on-disk edits, archive bytes, removal and restoration run
`bazel test //android/shaker_android_application:package_tests`.
`bazel test //tests/e2e:mobile_test` checks driver decisions and the edit
sequence with a simulated transport and needs no connected device.

## iOS

Use Xcode and an installed iPhone simulator runtime. The
[compact XCUITest suite](compact/README.md) exercises the installed app in a
new simulator and deletes the simulator afterward.

```sh
bazel run //tests/e2e:mobile -- ios --ipa /path/to/Shaker.ipa --review /tmp/new-review
```

Use a **simulator** IPA. The existing `E2E_IOS_IPA` and `E2E_IOS_DEVICE`
variables also work. Without a supplied IPA the driver builds an optimized
archive using the staged simulator compiler. Results go to `ios-compact`
under the review folder, or to a new temporary results directory.
