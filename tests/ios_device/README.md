# The Playground on a real iPhone

XCUITests that run on Nimbus' lab iPhone through `nimbus__xctest`
(`PlaygroundDeviceUITests.swift`). They drive the installed Playground and
Mobile Safari by bundle id and attach a picture of the screen for each case
to the run's `.xcresult`.

- **The app:** a run builds and runs Living Typography and Floating Menu
  under both of the shell's renderers and both project renderers, through
  the app's launch environment (`ISO_PLAYGROUND_RENDERER`,
  `ISO_PLAYGROUND_PROJECT_RENDERER`, `ISO_PLAYGROUND_TEMPLATE`,
  `ISO_PLAYGROUND_RUN_PROJECT`). It needs no taps, and an install from
  before Living Typography gets the project made.
- **The site:** the live site opens in Safari, with each template run by
  default and with `?projectRenderer=webGPU`.

## Building

CI builds them, in the release job: `run: release` attaches
`Playground-<version>-ios-device-tests.zip` to the draft, and `run:
device-tests` (any branch) uploads the same zip as the `ios-device-tests`
artifact. By hand:

1. On a Mac: `bazel run //tools/device_tests -- unsigned --out <dir>`.
2. Sign `<dir>/device-tests-runner.ipa` with `sign apple --ipa-kind
   development`. Its profile is a development one for
   `com.LoganShire.Playground.tests.*` that names the phone.
3. `bazel run //tools/device_tests -- archive --products
   <dir>/tests-products --signed <sign's out> --out <zip>`.

## Running on the lab's iPhone

1. Install the same release's `Playground-<version>-ios-alpha.ipa`. It's
   signed for development, for the lab's phones.
2. Upload the zip, then run it with `nimbus__xctest`. Pick cases with
   `--only-testing`, for example
   `PlaygroundDeviceTests/PlaygroundAppTests/testLivingTypographyMetalProject`
   or `PlaygroundDeviceTests/PlaygroundSafariTests`.
3. Download the `.xcresult`. Each picture is an attachment named for its
   case. A `-no-text` suffix means the case's first words never reached an
   accessibility element, which is expected under MetalRenderer.
