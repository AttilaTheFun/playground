# Slalom browser test

The standalone Wasm host runs the [Slalom scene](../../../Examples/Sources/Slalom/SlalomScene.swift) and [course](../../../Examples/Sources/Slalom/Course.swift) from the packaged Examples. It uses a small test entry point so it can build without Xcode preview macros.

Run these commands from the repository root with Playwright Core installed and `CHROMIUM` set to the browser executable.

```sh
bazel test //tests/e2e/slalom:SlalomGameTests
bazel build -c opt //tests/e2e/slalom:web_site
node tests/e2e/slalom.cjs bazel-bin/tests/e2e/slalom/web_site
```

The test plays and restarts a run at phone and desktop sizes. The first gate is worth one point. Steering straight down the middle misses the next gate. For the separate single-file FTLS player test, use [the versioned game interface](../../remix/fixtures/Slalom/Main.swift).
