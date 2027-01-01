# Shaker — compile-and-run Swift, inside an app

Shaker compiles SwiftUI on the device and runs it with Isomer. You can
write code yourself or [connect a local desktop agent](mac-agent.md).
The iOS app supports two ways to run a project.

- **Play (native)** — a full-screen modal: the reactor loads in-process
  under `WasmView` and renders with the REAL SwiftUI renderer
  (`IsomerTreeView`), edge to edge with no chrome — the project's SwiftUI
  is meant to feel like the whole app. Shake the device to get an alert with
  Dismiss/Cancel. The engine is the WasmView default, WasmKit's interpreter.
- **Web** — a sheet: the shared app's HTTP server (shared/app/WebRunServer.swift,
  the same on the iPhone, the Mac and Android) publishes the same bytes and
  the shell's web-run sheet (shared/app/WebRunSheet.swift, the Isomer
  module's `WebView`, the Mac's and Android's too) opens the DOM-renderer
  page (`web/index.html`, which injects the platform services over browser
  APIs): WebKit's own WebAssembly engine runs the reactor and the tree
  mounts as real DOM.

Both actions build first when needed. If compilation fails, Shaker
shows the diagnostics and keeps the source available for editing.

```sh
bazel run //apple/shaker_ios_application:run
```

## Projects and templates

Choose **Examples** to explore an editable package with eleven products.
Try **Living Typography** or **2048**. Open **Falling Vase** from
**Content** for the 3D editor. On a phone, use the project menu to open a
directory or to start a new project. See [creative projects](creative-projects.md)
for the templates, project layout and public editor APIs.

## The editor

**Content** shows the documents and the editors that can open them.
**Files** shows the package hierarchy. When Swift Source is enabled, open
a source file to edit it. Changes autosave. Use Undo to reverse an edit.
Product selection, SwiftUI previews and visual editors are independent.
Use Run for an executable, `#Preview` for an individual view or `#Editor` for
a model that supports direct manipulation.

You can work offline without an account. On a Mac, press ⌘, for
**Settings**. On a phone, tap the gear. Choose **General**, **MCP Setup**
or **Rendering** where a renderer choice is available.

### Working with an agent

On a Mac or Linux computer, open **MCP Setup** to invite a
[desktop agent](mac-agent.md). Choose whether to allow editing alone
or editing and preview. The agent follows the active Swift file.
Closing the file leaves the connection idle. **Disconnect** turns
off access throughout Shaker. A separate
[command-line session](automation.md#connect-an-agent-in-a-local-checkout)
can work in a checkout without opening the editor.

### Upgrading from a version with built-in chat

Shaker no longer signs in to OpenRouter. It leaves stored keys in place
and never reads, moves, logs or sends them. If you no longer use the key,
delete it on [OpenRouter’s API keys page](https://openrouter.ai/settings/keys).
This revokes access for every app that uses that key. It leaves the
inactive copy on the device. If you set `ISO_SHAKER_OPENROUTER_KEY`
yourself, remove it from your launch configuration too. Clearing browser
data or deleting project folders can erase your work.

## Foundation and the injected services

A guest app uses `URLSession`, `FileManager`, `UserDefaults` and
`@AppStorage` from Isomer’s Foundation. On Apple platforms the default
WasmKit engine keeps files in Application Support under `runs/<project-id>`.
The browser uses IndexedDB. The browser and the Apple host use
`dev.isomer.shaker.run.<project-id>` for preferences and provide each
project with its own keychain namespace. Android’s WasmView does not yet
provide a persistent home directory.
Models are `@Observable`: every Shaker compiler expands the
toolchain's prebuilt macros (iOS and Android load the plugin libraries,
the browser runs them as wasm: tools/browser_toolchain/README.md "Macros").

What stays a host service (`shared/platform_services`, swift_ffi
`@ExportedInterface`s the host implements natively, injected per preview
through `apple/platform_services_host`'s
`applePlatformDependencies(namespace:)`):

- `KeychainService.get(key:) async throws` / `set(value:for:) async throws`,
  per project
- `ImagePickerService.pickImage(maxDimension:) async throws -> String` — the
  platform image chooser (PHPicker on iOS, NSOpenPanel on macOS, the system
  content picker on Android, `<input type="file" accept="image/*">` on the
  web), returning a URL of a JPEG copy scaled to `maxDimension` (a `file://`
  copy natively, a blob URL on the web; "" when cancelled) for
  `AsyncImage(url:)`; installed separately (`installPlatformImagePicker`)
  so UI-less hosts can leave it out
- `AnalyticsService.track(event:)`, `ConfigurationService.flag(key:)`
- `DeviceMotionService.nextShake() async throws` — suspends until the next
  shake (UIKit motion events on iOS; the accelerometer on the web; throws
  where there is no motion so listener loops end); installed separately
  (`installPlatformDeviceMotion`), for agent-written apps. Shaker's
  own shake to leave a run is Isomer's `.onShake` (since isomer 0.69).

**Imported assets**: the composer's + menu imports photos and files into
the run's Documents (`imported/`; the transcript notes them, `list_files`
lists them), where an app reads them with `Data(contentsOf:
URL.documentsDirectory.appendingPathComponent("imported/<name>"))`.

**One renderer a platform** (0.38): a run is drawn with SwiftUI on iOS and
the Mac, the app with Compose on Android and React on the web. Settings no
longer offers Metal, OpenGL or WebGPU; the choice a Shaker stored
before is forgotten at launch.

Feature code reaches the services through `PlatformDependencies.keychain`
etc. (`import PlatformServices`). Async methods simply suspend: swift_ffi's
interface-method effects send a call id ahead of the arguments and the host
answers through the fixed `swift_ffi_async_resume` entry; the guest's Swift
concurrency jobs drain on the host's main queue. The system prompts
document the surface. The out-of-the-box **Pokédex** project is the example
apps' `Pokedex.swift` verbatim (assembled by a genrule with its URLSession
and FileManager helpers and a `@main`), so the same Swift runs in the
Shaker and in every example app.

## Deep links

`shaker://project/<id>` opens that project's last successful build
(`Documents/Projects/<id>/build.wasm`, saved on every build) full screen
with the services injected; the preview's "…" menu offers "Open full
screen" and "Share link". Relaunching without a link returns to the main UI.

## How a user build works

Two commands, mirroring bazel's own actions for isomer's examples'
`//wasm/hot_demo_feature` (mined from `aquery`):

1. `swiftc -target wasm32-unknown-wasip1 -sdk <WASI.sdk> -resource-dir
   <swift_static> -static-stdlib -parse-as-library -wmo -emit-object` over
   every shaker file, compiled **against the bundled SDK**;
2. `clang --target=wasm32-unknown-wasip1` linking the user object +
   the SDK archives (whole-archive) + `swiftrt.o` + the static stdlib with
   the reactor flags (`-mexec-model=reactor`, `--export-all`, 16 MiB stack).

**The bundled SDK** is `wasm_sdk_bundle` (tools/wasm/defs.bzl): a rule that
transitions its deps to wasm32 and collects the transitive `.swiftmodule`s +
static archives into one directory with a manifest — here the slim `SwiftUI`
module + the `hot_bridge` library (`HotBridge.swift` prebuilt, so user builds
never recompile the bridge). User code just writes `import SwiftUI`.

**The compile backend is a seam** (`ToolchainCompiler`):

- *Simulator*: a sim app is an unhardened macOS process, so it can
  `posix_spawn` the HOST SwiftWasm toolchain — the same binaries bazel uses,
  paths injected by `:run` via `SIMCTL_CHILD_ISO_SHAKER_*`. The iOS SDK
  hides `Process`/`posix_spawn`, so `Spawn.swift` resolves them with `dlsym`.
- *Embedded* (`--define iso_shaker_embedded=1`) — THE DEVICE BACKEND,
  working: swift-frontend + lld cross-compiled for iOS as static libraries
  (tools/shaker_toolchain, staged by build_embedded_toolchain.sh) and
  linked INTO the app (~145MB binary + 193MB of bundled WASI sysroot/static
  stdlib). Compilation is two in-process calls — `iso_swiftc_main` →
  `swift::mainEntry` as `swift-frontend -frontend` (spawns nothing) and
  `iso_wasm_ld_main` → a wasm-only `lldMain` — with diagnostics captured by
  dup2-ing a pipe over fds 1+2. Repeated in-process invocation requires the
  idempotent-init patch (see tools/shaker_toolchain/README.md).
  Compiling wasm produces pure data and running it (WasmKit's interpreter)
  needs no JIT pages, so the whole loop is iOS-legal — **verified on a
  physical iPhone 15 Pro** (2026-09-02): `install_device.sh autorun=native`
  compiles the sample in-process about 3s after launch, a second in-process
  compile 25s later also succeeds, and a `@TaskLocal` macro sample expands
  and renders. Both platform variants stage from the same campaign builds.

**Device packaging** (the part the simulator never exercises): iOS only
loads code the bundle embeds in `Frameworks/` *with a signature* — dylibs
shipped as resources are refused by dyld ("missing code signature"). So
`frameworkize_host.sh` (run by the staging script) wraps every host dylib
— the 13 compiler SwiftSyntax libs, the plugin server's own 13 swift-syntax
libs, the in-process plugin server, the prebuilt macro plugins — as a
framework with a SHORT name (`CSyntax`, `SPluginSrv`, …: install_name_tool
can only rewrite a load command in place when the new path is no longer
than the old one, and the simulator dylibs have no header padding — the
first attempt with long names silently left the simulator's references
dangling), rewrites install names to `@rpath/<N>.framework/<N>`, verifies
nothing still points at a `.dylib`, and the BUILD imports each one with
`apple_dynamic_framework_import` (rules_apple copies + signs them). Two
naming rules collide for the macro plugins: the frontend derives a plugin's
module name only from a `lib<Name>.dylib` file name (PluginLoader.cpp), and
rules_apple requires a framework's binary to be named after the framework —
hence `libSwiftMacros.dylib.framework/libSwiftMacros.dylib`, imported
`bundle_only` (copied + signed, never linked) and passed with
`-load-plugin-library`. Provisioning: free-team profiles last 7 days and
allow three sideloaded apps per device (`mint_profile.sh` refreshes; the
install error lists which apps hold the slots). The first launch right after
an install is sometimes refused by SpringBoard ("invalid code signature…
not explicitly trusted") and succeeds on retry — the script retries once.

**Macros work** (embedded backend): the compiler is built with swift-syntax
(`SWIFT_BUILD_SWIFT_SYNTAX`), and the staging ships the compiler's
SwiftSyntax dylibs (which the app links + rpaths into the bundle), the
in-process plugin server, and the PREBUILT macro plugins
(libSwiftMacros — `@TaskLocal`, `@DebugDescription` — and
ObservationMacros). Expansion is `-in-process-plugin-server-path` +
`-load-plugin-library` (per bundled plugin framework): the frontend dlopens
the server, the server dlopens plugin dylibs, still zero subprocesses.
Verified in the sim AND on device: shaker code using `@TaskLocal`
compiles and renders. Scope: PREBUILT macro dylibs only —
user-DEFINED macros would need compiling a host-arch plugin at runtime,
which real devices can't codesign (the simulator could; unwired). They ship
as embedded, individually signed frameworks (see Device packaging above).

**The web run** rides `runtime/hot_host.js` — a NEW generic browser host for
`iso_hot` feature bundles (the web peer of the native WasmView): it binds the
four `iso_hot` imports + WASI + inert swift_ffi stubs, drives
`iso_hot_start/render/event`, and mounts tree patches through the react
renderer. No generated bindings, so it can run a reactor compiled seconds ago
on a phone.

## Editor

The editor (`apple/host/CodeEditor.swift`, the iPhone's and the Mac's) is
one SwiftUI view over the platform's text view, a `UITextView` on the
iPhone and an `NSTextView` in an `NSScrollView` on the Mac, set up for code:
smart quotes/dashes, autocorrect, auto-capitalization and spell-check OFF
(the keyboard would otherwise turn `"` into `“`), Return keeps the previous
line's indentation (+4 after `{`); on the iPhone an ASCII-capable keyboard
and a **coding keyboard** accessory row above it with the characters code
needs (`" ' { } ( ) [ ] < > = : ; . , _ \ / $ ! ? & | * + - @ #`, Tab,
hide); on the Mac undo and the find bar (⌘F).
The editor shares Isomer Storybook’s Swift lexer and light and dark
palettes with the source browser in 3D Studio. It colors the original
`NSAttributedString` by UTF-16 range so that a change of appearance
preserves the text, cursor and Undo history.

**Syntax squiggles**: half a second after typing stops, the editor runs the
frontend's parse-only action (`swift-frontend -frontend -parse`, ~10ms
in-process on device, spawned `swiftc -frontend -parse` in the simulator)
on the buffer and underlines each error line (red dotted underline from the
error column to the end of the line) with the first message in a red footer.
All compiler invocations share one serial queue (`ToolchainCompiler.queue`)
because the embedded frontend is process-global state and its diagnostics
capture dup2s fds 1+2. `ISO_SHAKER_AUTORUN=check` logs the check for
every file (headless verification).

Build failures present in a sheet of read-only, selectable, wrapping
monospaced text (shared/app's `BuildDiagnosticsSheet`) with Done.

RSPM alternatives, if a richer editor is wanted (all resolvable through the
`swift_package` extension the way isomer's examples' `proto_greeter` pulls
SwiftProtobuf, or this module's graph AgentUI):
`twostraws/Sourceful` (SourceEditor: UITextView + Swift lexer + themes,
closest to this built-in), `raspu/Highlightr` (highlight.js in
JavaScriptCore, 180 languages), `mchakravarty/CodeEditorView` (SwiftUI,
language configurations, minimap), `simonbs/Runestone` (TextKit editor with
tree-sitter grammars — the heaviest, best for large files).

## Build failures and repeated builds

The Build Failed sheet shows selectable diagnostics. Run can reuse
the last successful build only when the project and the exact source
bytes both match.

Repeated in-process builds needed a second toolchain patch.
LLVM keeps a fixed table of 8 signal callbacks and every `InitLLVM` (once
per `swift::mainEntry`) registers another, so the 9th build aborted in
`report_fatal_error("too many signal callbacks already registered")` — a
compile ERROR did not cause it, the build count did.
tools/shaker_toolchain/llvm-signal-handler-reentry.patch re-points an
existing slot for a repeated callback instead; rebuild `LLVMSupport`
(`ninja -C build/<suffix>-llvm LLVMSupport`) and re-stage. Verified on
device: 10 consecutive builds with macros, then 3 consecutive failing
builds, no crash.

## Simulator gotchas (hard-won)

- **Module-cache poisoning**: the frontend's implicit clang-module cache
  lands in the container's `tmp/.cache/clang/ModuleCache`; simctl MIGRATES
  data containers on reinstall (new UUID, same contents), so cached `.pcm`s
  embed a dead absolute path and every later compile fails with
  "was compiled with module cache path …". No flag reliably redirects the
  implicit builds; `ToolchainCompiler` deletes the cache before each build.
- **Stale installs**: some simctl builds silently keep the OLD app bundle
  when version strings match (while still migrating the data container!).
  `run_shaker.sh` byte-compares the installed binary and force-reinstalls
  on mismatch.
- **Editor-vs-build races**: swiftc refuses inputs whose mtime moves
  mid-build; sources are snapshotted into the work directory first.
