# Independent Examples on Linux

Run these optional tests in the existing Linux build image with Xvfb, X11,
Xtst, libpng, SDL2 and software OpenGL. They start private displays without
access to your desktop, home directory, camera or photo library.

```sh
bazel test -c opt //tests/e2e/standalone:launch_tests
```

For the complete run, opt in to the apps' existing public network requests.
MapExplorer loads OpenStreetMap tiles. Hacker News, Pokédex and Meme Creator
load live stories, sprites and a sample photo. The offline Pokédex detail
test still runs separately with its built-in sample data.

```sh
bazel test -c opt --nocache_test_results \
  --test_env=SHAKER_LIVE_MAP=1 --test_env=SHAKER_LIVE_FEEDS=1 \
  //tests/e2e/standalone:launch_tests \
  //tests/fixtures/swiftui:installation_test \
  //web/shaker_web_application:browser_folder_test
```

Find the captured PNGs in the launch test's Bazel test outputs. Each
interaction examines pixels from a real application window. The scene
checks sample the viewport separately from the timeline and buttons.
They verify the room refines once at rest and remains interactive,
the full watch dial and camera switch fit in portrait, and a portrait
vase stays visible before and after impact. The compact map check waits
for tile coverage, then resets and pans using the controls. The offline
Pokédex check clears an empty search and opens a detail without artwork.

The build installs the shipped Examples.zip in an empty temporary home
using the same installer as Shaker, reads the indexed products and masks
Xcode preview macros. It compiles the original entry points and modules
against this checkout's public Shaker APIs and Isomer. It never runs the
package manifest. Apple builds use the version pinned in Package.swift.
Linux provides ShakerOffline and ImageIO for the software ScenePlayer
canvas. These checks do not establish Apple or browser rendering.
