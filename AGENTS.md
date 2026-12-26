# AGENTS.md — the Playground (AttilaTheFun/playground)

Context for AI agents (and new humans) working on the Playground. README.md
says what it is and where things are; isomer's AGENTS.md (AttilaTheFun/isomer)
is Isomer's own guide. If something here contradicts the code, trust the
code and update this file.

## What it is

The Playground (com.LoganShire.Playground, "Playground"): one SwiftUI
shell on six platforms for writing SwiftUI on the device (an agent writes
it, or you do), building it there with a Swift compiler the app carries,
and running it on Isomer. New projects start from its canned examples, the
templates (`shared/sample_sources`: Counter, Living Typography, 2048, Hacker News, Meme
Creator, Pokédex, Date Planner, Map Explorer, Floating Menu, and "This
website"), which live only here. Isomer's SwiftUI API is proven by the
Storybook (isomer's `examples/`), not here.

The shell is `shared/app` (App.swift: the projects in a sidebar and the
project open, Visor's two-column shape; a phone opens on the sidebar),
compiled against Apple's SwiftUI on iOS and macOS and Isomer's elsewhere.
What is platform-bound is the host's: `PlaygroundHostService`
(shared/app/Services.swift: compiling, running a build, the chat's network,
the renderer choice, the capabilities: "projects" where it compiles) and
`PlaygroundSurfaces` (the run surface, the code editor).

On Apple, `//shared/app:shell` omits Services.swift. The app links
`//apple/host:services` once, so the UI and its host use the same
`PlaygroundHost.service` instance. Keep the service module independent
of SwiftUI. Other platforms still compile `//shared/app:srcs` as a unit.

| Platform | App | Host | A build runs in |
| --- | --- | --- | --- |
| iOS | `apple/playground_ios_application` | `apple/host` (AppleHost: the embedded compiler, the web-run site, OpenRouter sign-in) | WasmView on WasmKit, SwiftUI or Metal |
| macOS | `apple/playground_macos_application` | `apple/host` (AppleHost: the compiler it carries, run as processes, the web-run site) | WasmView on WasmKit or a web view (a sheet) |
| Android | `android/playground_android_application` | Kotlin (PlaygroundServices.kt) | RunActivity (a process of its own), WasmView on WasmKit |
| Web | `web/playground_web_application` | index.html | the page's runner (hot_runner.js, run_services.js), the browser's engine |
| Linux | `linux/playground_linux_application` | `shared/desktop_host` (the compiler beside the app, run as processes) | the WasmKit loader's window (`playground_wasm_loader`) |
| Windows | `windows/playground_windows_application` | `shared/desktop_host` (the same) | the WasmKit loader's window |

Launch hooks (the process environment natively; an Android intent's `ISO_`
string extras; the web page's `ISO_` query parameters):
`ISO_PLAYGROUND_OPEN_PROJECT=<id or name>` opens a project,
`ISO_PLAYGROUND_EDIT_PROJECT=<id or name>` opens it with its code in the editor,
`ISO_PLAYGROUND_RUN_PROJECT=<id or name>` opens it and builds and runs it,
`ISO_PLAYGROUND_AUTORUN=all` compiles every project.

History: `examples/*/playground_*` in isomer until 0.15, then a repository
of its own (pinning isomer by commit), back in isomer as `playground/` at
0.35 (`examples/playground/`, part of the examples' module, from 0.39), and
this repository since 0.47, its history from isomer brought with it (the
paths rewritten to the root; commits before 0.35 are isomer's alone).

## The module

| Directory | What |
| --- | --- |
| `apple/` | the iOS app and its embedded-compiler staging scripts, the Mac app, `compiler` (how both build a project: ToolchainCompiler and its backends, the iPhone's in-process compiler), `host` (the Apple host and @main), `platform_services_host` (the services a run gets in WasmView) |
| `android/` | the Android app (Kotlin host: compile, run, the web-run site), `platform_services` (the services a run gets), the transcript stress app |
| `web/` | the web app, the splash page (the whole site is `//web/splash_web_application:site`), the transcript stress app |
| `linux/`, `windows/` | the desktop apps (built in a Linux container on a Mac, and on Windows) |
| `shared/` | `app` (the shell), `compiler` (what every Playground that carries its compiler shares: the build's arguments, the SDK, the build with a compiler carried as files, and that compiler assembled for the app, toolchain.bzl), `desktop_host` (Linux and Windows), `sample_sources` (the templates' sources), `transcript_stress_application` |
| `tools/` | `playground_toolchain` (the iOS and Android compilers), `browser_toolchain` (the compiler as WebAssembly), `playground` (dev compile server, headless Chrome drivers, the site's packaging and the hot-reload publish scripts, template history), `ci` (CI's scripts), `proof` (the release's proof), `testing` (cdp.py, isomer's headless Chrome driver), `signing`, `variant`, `ci_device` |
| `tests/` | `templates` (every template compiles), `project_runs` (the web page's runs, under Node), `e2e` (what a reader does, on an emulator and a simulator), `ios_ui_probe` (a manual XCUITest); the release's proof is `tools/proof/proof.py` |
| `.github/` | CI (`workflows/build.yml`: its release job also deploys the site and its main and release jobs check the pins), CODEOWNERS |
| `docs/` | `playground.md` (the iOS app), `playground_web.md` (the web app, the site, publishing), `platforms.md` (every `#if` left in the Playground's Swift, and why it stays: keep it current) |

- **A Bazel module of its own**, `playground` (since 0.47; part of isomer's
  examples' module before): labels here are `//...`, isomer's
  `@isomer//...`. isomer comes from the project's registry by version
  (`.bazelrc` lists it before the BCR); its Swift, AgentUI and UpdateKit
  through `third_party/swift_packages/Package.swift` (by exact
  version: `tools/released_pins.sh` checks them). AgentUI's targets that import SwiftUI depend on
  `@isomer//:swift_ui` (`configure_package` in MODULE.bazel): Isomer's on
  wasm and Android, nothing on Apple. Foundation there is the Swift SDK's
  (since isomer 0.56: MODULE.bazel registers Isomer's Swift SDKs, the plain
  ones, from AttilaTheFun/isomer_hermetic_toolchains), so nothing depends on
  a Foundation; the Playground SDK carries the wasm SDK's for the apps'
  compilers (isomer's `wasm_sdk_bundle` takes it from the registered SDK,
  since isomer 0.57; the Playground's own rule did before). Run Bazel from the
  repository's root.
- **Signing is the builder's**: an iPhone build takes its Apple team from
  `ISOMER_TEAM_ID` (`common --repo_env=ISOMER_TEAM_ID=<team>` in an untracked
  `.bazelrc.user`; `tools/signing`). No team, profile, device identifier or
  person's name goes in a tracked file.
- **Versions**: MAJOR.MINOR.BUILD, as isomer's. MODULE.bazel and the apps
  commit MAJOR.MINOR.0 (iOS and Mac `Info.plist`, Android `version_name`,
  the web page's and the desktop hosts'); CI stamps each build's own,
  MAJOR.MINOR.N, from the repository's own releases and tags
  (`tools/ci/stamp_apps.sh`, `tools/ci/version_from_tags.sh`), and a
  release is tagged vMAJOR.MINOR.N. Android's `version_code` is
  MAJOR×1,000,000 + MINOR×1,000 + N; `CFBundleVersion` stays 1.

## Rules

- **The staged compilers** (`apple/playground_ios_application/embedded_toolchain`,
  `android/playground_android_application/toolchain`) are gitignored (the
  repository root's `.gitignore`) and about 1 GB together. Both carry the
  toolchain's prebuilt macro plugins (ObservationMacros, SwiftMacros) and
  the in-process plugin server; the browser's compiler runs them as one wasm
  module (tools/browser_toolchain/README.md "Macros"). A fresh clone does
  not have them, and the apps then build but cannot compile; never delete
  them from a checkout that has them. The Mac's and Linux's are not
  staged: Bazel assembles them from the toolchains rules_swift registered
  for wasm32 (shared/compiler/toolchain.bzl: the host toolchain's
  swift-frontend, wasm-ld, macro plugin server and plugins, thinned to
  arm64 on a Mac, and the wasm SDK's sysroot and static stdlib, about
  470 MB: the Mac's Resources, beside the Linux app). That is the building
  machine's compiler, so a Mac app built on Linux takes a staged one
  instead: when the gitignored
  `apple/playground_macos_application/staged_toolchain` is there (a
  playground_toolchain/ tree a Mac assembled), the Mac's Resources are it
  (CI builds the Mac app on a Mac, so it stages none). CI stages the others
  from this repository's `compilers` release (each archive an asset named
  by its SHA-256) with tools/ci/stage_playground_compilers.sh
  (`ios-simulator`, `ios-device`, `android`, `android-x86_64`, and `web`:
  the browser's compiler as stage_bundle.sh writes it, which package_site.sh
  --toolchain-from takes; a new archive is uploaded there by a maintainer,
  tools/ci/publish_compilers.sh, and its SHA-256 changed in the script). Windows has no such
  toolchain in rules_swift; its package takes the build VM's installed
  Swift's (tools/proof/proof.py does), with the wasm SDK's data
  and the Playground SDK from the Mac. Linux's lld wants Ubuntu 24.04's
  libxml2 and ICU 74, which its package.sh carries in lib/.
- **Copies of isomer's examples' files**: `shared/sample_sources` began as
  isomer's `examples/shared/example_application`'s (the template sources;
  they live only here now), `apple/platform_services_host` is
  `examples/isomer/apple/platform_services_host`, `android/platform_services`
  is `examples/isomer/android/platform_services_wasm` (`examples/<platform>/…`
  before isomer 0.69). Another repository's files cannot be labels
  here, so they are copied: when isomer's examples change (or isomer's
  platform services change shape), these follow by hand. `samples.bzl` drops `import` lines
  (and the Linux/Windows `FoundationNetworking` block) when it assembles a
  template.
- **Templates out of the box**: a project made from a template and never
  edited takes the current template at launch (`TemplateHistory`, the
  fingerprint of every version ever shipped). After a template changes (a
  sample source, `samples.bzl`, `Splash.swift`) and the change is committed,
  run `tools/playground/template_history.py` (with an isomer checkout beside
  this one, for the history before 0.35) and commit what it writes.
- **The web-run site** of the iOS and Android apps takes its bridge from the
  web app's compiled bindings (`//web/playground_web_application:app_bridge_js_files`):
  a platform service the page injects must exist there.
- **Publishing** the web site or a hot-reload feed is deliberate, never part
  of a build or a test. The site: `tools/playground/package_site.sh` makes
  `playground-site.tar.gz`, which CI's alpha job attaches to the draft
  release it makes, and the Build workflow's release job deploys it to
  https://attilathefun.github.io/playground/ when the release is
  published (or by hand; docs/playground_web.md "Publishing"). Never
  commit the site: it is about 115 MB of compiled output. A hot-reload feed:
  `tools/playground/publish_hot_reload.sh`.
- **CI** (`.github/workflows/build.yml`, as isomer's): on GitHub's own
  runners alone, nothing of Shireworks at run time (no self-hosted runner,
  remote cache, signing service or lease). The web, Linux and Android build
  together in Swift's image on x86_64 Ubuntu (`tools/ci/job_tools.sh`,
  `tools/ci/container_build.sh`), the iPhone and the Mac on `xcode-27` Macs
  with their own Xcode. A pull request's `container` builds the web, Linux
  and Android apps and runs the tests without a GUI; it has no macOS job
  (the owner, 2026-11-13: Apple builds at release verification), so the
  iPhone and Mac apps build in `verify-apple`, or on a branch by hand with
  `run: container-apple`, and a nightly `populate-apple` that fails opens an
  issue, "Nightly Apple build failed on main" (or comments on the open
  one); main's `populate` (each
  merge) and `populate-apple` (each night, and by hand with `run:
  populate-apple`: a public repository has five macOS runners, which an
  Apple build on every merge kept from the pull requests') build everything
  into GitHub's cache and BuildBuddy's
  (`tools/ci/ci_bazel.sh`: the BUILDBUDDY_API_KEY secret reaches every job
  on GitHub's runners, a pull request's too, each reading and writing, a
  pull request's and a branch's in an instance of their own so nothing
  unreviewed reaches the signed builds' cache). A fork's pull request has
  no CI (no Nimbus runner takes one), and GitHub counts its skipped `pr`
  as passed: nobody merges one directly, a branch of this repository
  carries it. By hand (`run:`):
  `verify` (the builds and the tests, no proof), `proof` (the screenshot
  proof alone, ahead of a release), `prerelease` and `release` (the
  release's with verify and the proof; the builds, signed in the job with
  the `release` environment's keys by AttilaTheFun/build_tools' `sign`,
  built before the keys are in a step's environment (`//tools/ci_tools`),
  which names them and writes builds.json, and a draft
  release: CI's, never an agent's). One build a platform, signed
  once: an Alpha while its release isn't published, Production once it is,
  so publishing changes no file. There is no adhoc run.
- **A person's own phone is not a test device.** Install a build there only
  when its owner asks, read the installed version back, and stop: no
  launching, tapping, screenshots or autorun hooks unless they ask for
  exactly that. Test on the iOS simulator and the Android emulator (or a
  phone kept for testing, through `ANDROID_SERIAL`).

## Verifying

- `bazel test //...`: the site-import tests (a page with a missing module
  is silently blank; CI runs them), `project_runs_test` (the web page's
  runs keep apart; CI too) and `templates_compile_test` (every
  template compiles and links against the Playground SDK with the host
  toolchain: a Mac's, so not in CI's container). On every change of isomer
  or a dependency.
- `bazel build //...`, and the apps as they ship:
  `--ios_multi_cpus=sim_arm64 //apple/playground_ios_application`,
  `-c opt //web/splash_web_application:site`,
  `-c opt //android/playground_android_application`.
- **`tests/e2e/run.py [android] [ios]`** before a build goes to anyone's
  phone or a release: what a reader does, against the builds that get
  installed. Android (the hermetic emulator, `emulator-5554` only, booted
  if none is up and killed after; the app's data cleared first, so the
  projects are the templates'): the app compiles 2048 on the emulator, then
  every other template (the Pokédex's `@Observable` needs the staged macro
  plugins); "Run on the web" must serve a page that loads in headless Chrome
  with no failed request or script error (`page_check.js`), and "Run" must
  start the build in its own window and survive a swipe. iOS (its own
  simulator, `playground-e2e`): "Run on the web" must show the project
  inside the app's web-run sheet, read through Isomer's XCUITest driver
  (`examples/tests/safari_probe` in an isomer checkout: `ISOMER`, default
  isomer beside this one). It exists because
  "Run on the web" reached phones blank twice: the site's file list missing
  a module, then a stale APK.
- **A release's proof** is CI's (the Build workflow run by hand,
  `tools/ci/proof.sh`, `tools/proof/proof.py`): the Playground on every
  tier-1 platform, each with its one renderer (`review-<platform>-playground`,
  app "Playground", the version `version_name` says): its projects, a
  project open, and 2048 and the Pokédex built on the device and running,
  written in Reviews' format 2 (`tools/ci/proof_write.swift`): each picture
  an item under an id stable from release to release,
  `<platform>/<device>/<screen>` (`ios/phone/game2048`,
  `web/desktop/pokedex`), its screen the capture's file name in
  `tools/proof/proof.py`. CI compares nothing: Reviews compares a release's
  proof with the previous release's, item by id, and a release's draft
  carries it as proof.zip. All of it in the one release job, on Nimbus' CI
  image: the apps built on Linux, the web pictured in its Chrome, Android
  under its Waydroid, and the iPhone and the Mac in juicebox, its own macOS
  (`juicebox-ci run -- tools/ci/proof.sh --stage shoot …`; relative paths,
  since macOS sees the checkout elsewhere). Only CI's proof counts; Reviews
  holds a release until its commit has one. Run by hand elsewhere, stamp the build's version into the
  working tree first (`tools/playground/stamp.py 0.47.N`) and check the
  files out after; the web Playground's compiler is the in-browser one an
  earlier site staged (`--web-toolchain <its app/toolchain>`).
  `tests/e2e/run.py` still drives what a reader does on an emulator and a
  simulator before a build goes to a phone.
- iOS: on a simulator. `bazel run //apple/playground_ios_application:run`
  builds, installs and launches there with the host toolchain; with the
  embedded compiler staged for the simulator the app compiles in-process, and
  `SIMCTL_CHILD_ISO_PLAYGROUND_AUTORUN=native` builds a sample and logs
  `[playground] compiled N bytes`. Shut the simulator down after.
- Android: on isomer's hermetic emulator (`bazel run @isomer//tools/android/emulator
  -- -no-window`); kill it afterwards.
- Web: serve the site (`bazel run //web/splash_web_application:serve`, or
  the dev compile server, docs/playground_web.md) and drive it with
  `tools/playground/cdp_eval.js`; the manual
  `//web/playground_web_application:smoke` test does a whole
  compile-run-tap. Stop every server and headless Chrome you start.
- On a phone, when its owner asks for the build:
  `DEVICE=<udid> apple/playground_ios_application/install_device.sh` and
  `tools/install_android.sh <serial>`. Both BUILD and then install (never
  install an APK or IPA from a path an earlier build left: 0.19's Android
  install was a build from before the last fix); the Android one also checks
  the packaged "Run on the web" site and has ART compile the app ahead of
  time (`cmd package compile -m speed`: a sideloaded app's Kotlin and
  Compose otherwise run interpreted until the phone's idle maintenance).
  Neither launches the app.

## What a build runs on

WasmKit (the optimized fork, isomer's MODULE.bazel `wasmkit`) on every
native platform since 0.38; WAMR is gone.

- **iOS**: in-process under `WasmView`, on WasmKit (`WasmRuntimeRegistry`'s
  default), drawn by the SwiftUI tree renderer or, by the Settings choice,
  MetalRenderer over Metal; the engine WasmKit, or WebKit's JIT in a web view out
  of sight (Settings' Run); or as a web page in the shell's web-run sheet
  ("Run on the web", served by the shared app: shared/app/WebRunServer.swift,
  a loopback HTTP server on BSD sockets; the host gives only the site).
- **macOS**: under `WasmView` in a sheet, the SwiftUI tree renderer, on
  WasmKit or the web view as the iPhone; or in the web-run sheet.
- **Android**: in its own window and process (`RunActivity`, `:run`) under
  the Android WasmView: WasmKit as a Swift library of its own
  (isomer_android's wasm_view:engine_native), which is why a run
  has a process of its own (one Swift runtime a process); or in the web-run
  sheet's WebView.
- **Web**: in the page, on the browser's own WebAssembly engine.
- **Linux, Windows**: the WasmKit loader's window, a child process.
