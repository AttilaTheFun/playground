# Shaker

[Shaker](https://attilathefun.github.io/shaker/) is a creative environment for Swift packages.

[Open the web app](https://attilathefun.github.io/shaker/app/) · [Quick Start](https://attilathefun.github.io/shaker/quick-start/) · [Documentation](https://attilathefun.github.io/shaker/documentation/) · [Examples](https://attilathefun.github.io/shaker/examples/) · [Native apps](https://github.com/AttilaTheFun/shaker/releases/latest)

Open **Examples → Content → Falling Vase** to edit an object in
[3D Studio](docs/studio-source.md). Use **Show Source** to see the Swift
behind it. Changing a value in either representation edits the same project.
Start a [Creative Album](docs/creative-projects.md) to combine 3D models
with [images and sounds](docs/media-recipes.md). A project can offer
[custom editors](docs/wasm-editor.md) and omit the Swift source editor.
Try [Design Workshop](docs/design-workshop.md) to size a mounting plate
and lay out an LED indicator board.

To try both tools with the included samples, choose **File → New Project…**
on Mac or **Project Options → New Project…** on the web. Pick **Creative Album**
for visual editing. Choose **Creative Album with Swift Source** to see the code too.

- Open **Content → Daybreak** and choose [Live Trace…](docs/live-trace.md).
  Try **Color**, then **Apply**. Choose **Flatten…** to edit individual paths.
- Open **Content → Chime** and choose
  [Analyze Current Input](docs/media-recipes.md#turn-a-wav-into-editable-swift).
  Compare the original with a Swift instrument. Choose **Keyboard** to play
  it and record a take. Use **Analyze WAV…** to try your own recording.

You can also [run tools from the CLI or MCP](docs/wasm-tool.md#run-a-built-in-tool)
or [build your own](docs/wasm-tool.md#build-your-own-tool).

Choose **New Project → Slide Deck** to edit and present slides. Under
**Import & Export** (or **Files** on smaller screens), preview a PowerPoint
file before inserting or replacing slides. Check the warnings for changes
to formatting and unsupported objects. Export a new PowerPoint file with
speaker notes or a PDF with one page per slide and no speaker notes.

Shaker runs on iOS, macOS, Android, the web, Linux and Windows with
[Isomer](https://github.com/AttilaTheFun/isomer). Write and run SwiftUI
locally without signing in. On Mac, choose **File → New Project…** to
start a SwiftUI app or **File → Open…** to select a Swift package folder.
Choose **Project → Run** (⌘R) to open a supported app in its own window.
See [preview and Run](docs/automation.md#preview-and-run-on-apple-platforms)
and [project export](docs/project-export.md).

On Mac or Linux, **Settings → MCP Setup** lets a [desktop agent](docs/mac-agent.md)
work on the active Swift file. Shaker autosaves both your edits and the
agent’s. Use Undo to reverse a change. You can also use the
[CLI](docs/automation.md) in a separate checkout.

Open the [Examples package](Examples/README.md) to edit any of eleven
apps. In 2048, try changing the directions under the board. In
[Living Typography](docs/shaker_web.md#living-typography), drag the sphere
through the text. To explore a 3D project, start with Living Room or
Pocket Watch.

For a complete game, clone [Orbit](https://github.com/AttilaTheFun/orbit).
Open the checkout in Shaker on a Mac and select **OrbitCLI**. Run the
guided flight and verify that it finishes with six voices. The game and
the command share one Swift library.

| | Target | Renderer | Projects (compiler) | A run |
| --- | --- | --- | --- | --- |
| iOS | `//apple/shaker_ios_application` | SwiftUI or Metal | swift-frontend and lld linked into the app | Package products open in a sheet. Supported SwiftUI builds run as Wasm. |
| macOS | `//apple/shaker_macos_application` | SwiftUI or Metal | swift-frontend and wasm-ld in the app, run as processes | Package products open in a separate window. Supported SwiftUI builds run as Wasm. |
| Android | `//android/shaker_android_application` | Compose, OpenGL | swift-frontend and wasm-ld in the APK | its own window (WasmKit), or a web page in the app |
| Web | `//web/shaker_web_application` | DOM, WebGPU | the compiler as WebAssembly, in a Worker | in the page |
| Linux | `//linux/shaker_linux_application` | OpenGL | swift-frontend and wasm-ld beside the app, run as processes | its own window (WasmKit) |
| Windows | `//windows/shaker_windows_application` | Direct3D | swift-frontend and wasm-ld beside the app (the build machine's Swift's), run as processes | its own window (WasmKit) |

The [headless tools](docs/automation.md) support editing, simulation, rendering and export.

The six apps share one shell in `shared/app`. Isomer’s Storybook
shows how to use its SwiftUI API.

The transcript stress apps use AgentUI on Isomer. Their targets are `//web/transcript_stress_web_application` and
`//android/transcript_stress_android_application` (source in
`shared/transcript_stress_application`): a long agent conversation, to see
how a large transcript scrolls and streams. The web app is published with a
front page beside it (`//web/splash_web_application`, the whole site is its
`:site`).

## Build

This repository is a Bazel module of its own, `shaker`, an application
on Isomer: isomer by version from the project's registry
(AttilaTheFun/bazel_registry, listed before the BCR in `.bazelrc`), and
isomer's Swift, AgentUI and UpdateKit through
`third_party/swift_packages/Package.swift` (by version). Run Bazel from the repository's root:

```sh
# iOS simulator, compiling with the host toolchain
bazel run //apple/shaker_ios_application:run
# iOS, onto a phone (installs, does not launch; the compiler must be staged
# first, see below; the Apple team comes from .bazelrc.user, see below)
DEVICE=<udid> apple/shaker_ios_application/install_device.sh
# the web site
bazel build -c opt //web/splash_web_application:site
# Android
bazel build -c opt //android/shaker_android_application
bazel test //...
```

An iPhone build is signed with your own Apple team: put
`common --repo_env=ISOMER_TEAM_ID=<your team id>` in `.bazelrc.user`
(untracked; `tools/signing`). Simulator, web and Android builds need nothing.

The compilers are not in git; they are far too large. They are built once by
`tools/shaker_toolchain` (iOS, Android) and `tools/browser_toolchain`
(web), then staged into gitignored directories by
`apple/shaker_ios_application/build_embedded_toolchain.sh` and
`android/shaker_android_application/stage_toolchain.sh`. Without them the
iOS and Android apps build but cannot compile; the READMEs in those tools
directories are the instructions. CI stages the compilers it ships from
this repository's `compilers` release (`tools/ci/stage_shaker_compilers.sh`).

## Where things are

- `docs/shaker.md`: the iOS app. `docs/shaker_web.md`: the web app,
  the site and publishing.
- `tools/shaker`: the web dev compile server, headless Chrome drivers, the
  site's packaging script and the hot-reload publish script.
- `MODULE.bazel` declares what isomer asks of its consumer (the Swift
  toolchains and SDKs, the Android and Apple toolchains), as isomer's
  `examples/MODULE.bazel` does; keep the two in step when isomer's change.
- `.github/workflows/build.yml` and `tools/ci`: CI (a pull request's build
  and tests without a GUI, main's cache, and by hand the proof, a
  pre-release and a release); `tools/proof/proof.py` pictures the apps for the proof.
- `AGENTS.md`: how the module is laid out, built and tested, and its rules.

The web site is https://attilathefun.github.io/shaker/ (the Shaker
at `app/`): `tools/shaker/package_site.sh` packages it as
`shaker-site.tar.gz`, which CI attaches to a draft release, and the
Build workflow's release job deploys it to GitHub Pages when the release is
published, or by hand (`docs/shaker_web.md`,
"Publishing").

Shaker began as Playground, `examples/{apple,web,android}/playground_*` in isomer
until Isomer 0.15, then a repository of its own until it came back to
isomer, as `playground/`, at 0.35 (`examples/playground/` from 0.39), and
this repository since 0.47, its history from isomer brought with it.

## Moving from Playground

On iPhone and Android, Shaker installs as a new app with the sample projects. It leaves your existing Playground projects in the older app.

On desktop, Shaker can copy projects from the old Application Support folder before opening its first library. On the web, use the same browser profile and origin to copy your projects. The two apps keep separate copies after the move. You may need to sign in again.

## License

Shaker uses the [Apache License 2.0](LICENSE). The Shaker Folio font
subset and metrics use the [SIL Open Font License 1.1](THIRD_PARTY_NOTICES.md#shaker-folio).
See [third-party notices](THIRD_PARTY_NOTICES.md) for the included components.
