# Slalom

Drag the skier through the flags. To change the course, edit `gateWidth()` or `downhillSpeed()` in [Main.swift](Main.swift). The Swift package and the [source player](https://attilathefun.github.io/shaker/play/) use this same file.

## macOS

In this directory, use Apple's Swift 6 toolchain and macOS 14 or later.
Review the package before building. Both commands run the Swift code in
Package.swift. Opening the folder in Shaker only reads it as text.

```sh
swift run Slalom
swift test
```

The package has no dependencies. Open Package.swift in Xcode to inspect the executable and its tests. To embed the scene in an iOS application, include Main.swift and SlalomScene.swift in a signed app target and present `SlalomScene()`.

## Linux and web

From the Shaker repository root, use the configured Bazel toolchain. Isomer supplies the SwiftUI implementation. Bazel builds the scene and game as a library and links it to the same SwiftUI app used by the Apple executable.

```sh
bazel run //Examples/Slalom:linux
bazel run //Examples/Slalom:web
bazel test //Examples/Slalom:SlalomGameTests
```

With Chromium and Playwright Core installed, check steering and restarting
at phone and desktop sizes. Set `CHROMIUM` to the browser executable.

```sh
bazel build -c opt //Examples/Slalom:web_site
node tests/e2e/slalom.cjs bazel-bin/Examples/Slalom/web_site
```

## Compare the simulation

The FTLS source player supplies its own presentation around Main.swift. Its input is just that file. The package manifest, SwiftUI app and tests stay outside the shared link. To compare the first gate with the package test, run from the repository root.

```sh
bazel run //:shaker -- run "$PWD/Examples/Slalom/Main.swift" --start --frames 90 --x 180
```

At 90 steps of 1/60 second, steering at x = 180, the skier has scored one gate. Keep steering straight to miss the next one.
