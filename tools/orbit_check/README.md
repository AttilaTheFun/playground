# Orbit checks on Linux

Run from the repository root with the CI image's Swift, Bazel, and Chrome for Testing.
The ordinary Linux test sweep includes the headless game, package and browser checks.

```bash
bazel test -c opt //:ShakerWorldTests //:OrbitTests //tools/orbit_check:site_test
bazel test -c opt //tools/orbit_check:orbit_package_test //tools/orbit_check:orbit_browser_test
scratch="$(mktemp -d)"
swift build --package-path Examples --scratch-path "$scratch" --product Orbit --jobs 2 \
  --configuration release --disable-automatic-resolution
bazel build -c opt //tools/orbit_check:orbit-check //Examples/Orbit:web_site
bin="$(bazel info -c opt bazel-bin)"
"$bin/tools/orbit_check/orbit-check" --orbit "$scratch/release/Orbit" --site "$bin/Examples/Orbit/web_site"
```

Use `--chrome /path/to/chrome` to select another Chromium with WebGPU and
SwiftShader. To fly the entire route with touch controls, run the same
checker with `--pilot` in the ordinary Linux CI container.

```bash
"$bin/tools/orbit_check/orbit-check" --orbit "$scratch/release/Orbit" \
  --site "$bin/Examples/Orbit/web_site" --pilot
```

The pilot taps “Begin flight” in a fresh portrait session and uses the
stick, Jump, Pull, Flip and Ring. Each step logs the location, voice
count and hint. The pilot waits for Chime’s pulse and follows the swing
past Eclipse back to the Meadow. The check requires “Dawn returns” and
all six voices. In a separate flight the pilot holds right at launch,
overshoots Frost and saves both the take and a landing test in Theater.
The checker regenerates the test from the downloaded take on Linux,
compares the two files byte for byte and checks the restored approach.
Camera pauses use the duration of stereo audio submitted
by the game so slow frames have time to settle. The regular Theater
check then runs on a new flight.
Add `--tour` with or without `--pilot` to watch a separate guided flight
in landscape after Theater. The check sends a blur event in flight, verifies
that sound stops and resumes with the pilot, then follows the six voices
home. In a second tour, take over and use the gravity device. Every scheduled
buffer must end within 200 ms of the audio clock, including the last fade.

The remix check focuses the selected planet in its own Metal viewport, edits
the orbital radius, undoes and redoes it, and returns to the pilot. The changed
orbit, gravity and running speed must survive both the Swift ZIP and the link.

The checker compares the headless recording and replay, then replays a
one-tick cut to catch a player that always runs the demonstration. In a
fresh browser profile it taps Jump, steers to the Frost beacon, then opens
Theater. It checks that the free camera moves while time is frozen, starts
a shorter take with a different tool selected, switches takes twice, and
resumes the branch. It also checks graphics submissions, stereo sound,
storage names, and page requests. Chromium reads the site through a private
DevTools pipe at a nested path. No HTTP server or npm install is needed.
The checker opens a replay with 360 analog changes through the file picker,
copies a compact link, and downloads the unpacked replay in a new profile.
It checks every input and replays both formats with the native executable.
