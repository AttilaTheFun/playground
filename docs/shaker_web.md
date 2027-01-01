# Shaker on the web

`web/shaker_web_application` builds the Shaker shell from SwiftUI
sources compiled to WebAssembly. The shell uses the DOM by default and
can draw through MetalRenderer on WebGPU. Select a project in the sidebar,
edit its code and choose **Run Product** to compile the selected executable
and open the result in its own view.

## Create or open a browser project

The first launch unpacks `Examples.zip` into an editable browser copy.
Select **2048**, run it, then try changing the score header in
`Sources/Game2048/Game2048.swift`. Deleting Examples keeps it removed
until you choose **Project Options → Open Examples**. Existing edits
survive updates.

Choose **Project Options → New Project…** to start with one executable
and a `#Preview` in `Sources/MyApp/App.swift`. Existing standalone apps
and their saved history stay in their original editor.

**Download Swift ZIP** saves a package you can unpack and review in Xcode.
**Project Options → Open Swift ZIP…** imports another copy of a Shaker
archive with a root manifest. The browser can edit Swift sources,
`README.md` and `Package.resolved`. It keeps other files, including binary
resources, read-only and includes their original bytes in the next ZIP.
See [browser package limits](../web/shaker_web_application/README.md).

Choose **+ > Open…** to select a folder of Swift sources. Shaker copies
the Swift files, including Package.swift, into this browser's project
library. Hidden folders and build output are skipped. One copy can contain
up to 2,048 Swift files totaling 16 MiB. Choosing the same folder again
creates another independent copy.

Expand the project in the sidebar to edit a file. Changes and the selected
file are saved in the browser. The original folder stays unchanged. Browser
storage can be cleared or evicted, so keep important work outside the browser
too. **Delete Browser Copy** removes only the copy. Reload other tabs to
refresh their project lists.

Each folder edit checks the saved source and writes to IndexedDB in one transaction.
If a different tab changed the file, autosave pauses with your draft still
in the editor. Use **Save a Copy** to download your text, then **Reload**
to reopen the saved version. A running app has its own files and settings.

Use **Open Quickly** (⌘⇧O, or Ctrl+Shift+O) to find files by name, path
or initials. **Reveal in Sidebar** (⌘⇧J, or Ctrl+Shift+J) expands the
selected file’s folders. On phones, **Show Project Files** opens the same
tree over your editor. Expand Package.swift to see declared dependencies
and the products referenced from them. Click its name to edit the manifest.

The product menu lists libraries and executables in declaration order. It
remembers your choice. The starter opens on a self-contained executable.
Imported packages start with their first declared product.
**No Product** means the folder has no products the literal manifest reader
can identify. The browser never runs the manifest or fetches dependencies.

**Run Product** builds a SwiftUI app from one local executable target with
an @main entry point. Each Swift file retains its own imports and private
declarations. Targets with dependencies or resources, more than 256 source
files or over 4 MiB of Swift require SwiftPM. With no selected product,
**Run File** can run a standalone SwiftUI app from the selected file.

**Preview** runs a selected file-level #Preview beside the source. When
the file belongs to the selected local target, its companion declarations
are available too. For standalone apps, save App.swift to see **Preview**.
**Run Product** and **Run project** ignore preview blocks and open the app
in its own view with a close button and an inspector for logs and the view
hierarchy. The editor keeps the original text and previews have their own
app storage. Opening or restoring a folder never compiles it.

The Linux CI jobs run a Swift test in a fresh Chromium profile with no
compiler bundle. It creates a package, edits its source, selects the
manifest, then pastes a filename into Quick Open and presses Return in the
same frame. It checks that the edited source opens and survives reload.

```sh
bazel test -c opt //tools/browser_check:editor_browser_test
```

With Chromium and `playwright-core` installed, check the actual picker,
two-tab conflicts, downloads, reload, compiler errors and development-server
boundary. The second and third tests use a staged browser toolchain.
The second builds a file-writing guest and checks storage isolation.
The third runs a two-file app, a named preview, a new package and an
edited copy of 2048. It checks phone and desktop controls and ensures
stale builds cannot launch. Pass a final directory to save screenshots.

```sh
bazel build -c opt //web/shaker_web_application:shaker_web_application_site
node web/shaker_web_application/browser_folder_test.cjs \
  bazel-bin/web/shaker_web_application/shaker_web_application_site
node web/shaker_web_application/browser_folder_run_test.cjs \
  bazel-bin/web/shaker_web_application/shaker_web_application_site /path/to/toolchain
node web/shaker_web_application/browser_product_test.cjs \
  bazel-bin/web/shaker_web_application/shaker_web_application_site /path/to/toolchain
```

## Upgrading a browser library

Before booting the editor, `migrate.js` makes a one-time copy of the existing project library, settings and per-project run files on the same origin. It handles older localStorage projects and IndexedDB files, including blocks and the journal of pending writes. Close older tabs first. The old data stays in place. A project already run under the new bundle identifier keeps its own files.

With Chromium and `playwright-core` installed, run the migration check in a fresh browser context.

```sh
bazel build -c opt //web/splash_web_application:site
node tests/e2e/project_migration.cjs "$(bazel info -c opt bazel-bin)/web/splash_web_application/site"
```

## Optional FTLS compiler for local development

The standard site uses its usual compiler. A separate local build adds
[FTLS](https://github.com/AttilaTheFun/ftls) and a prelinked SwiftUI
reactor. The test below opens that build with `?compiler=ftls` and
supplies a tap counter directly to the compiler. The browser loads the adapter and compiler from `./ftls/` on the first
compile and the host on the first run. The default path requests no
FTLS files, even when you run a project. If the adapter is missing or
the source is unsupported, the page shows a diagnostic. Remove
`compiler=ftls` and reload to use the standard compiler. The page never
retries a failed edit with it.

The Worker compiles the original project text in memory, including
the @main wrapper, the screen and the button action. This path supports
a single screen with one private `@State` Int, Text, stacks, buttons
and a limited set of modifiers. It uses a versioned interface over
Isomer's public SwiftUI APIs. Larger apps generally need the
standard compiler. The adapter follows the pinned SDK's behavior for
string titles. There is no translation support in this version.

The page's `__shakerHost.compile(source)` and `run(project)` hooks
can replace an active guest. Matching project, screen, navigation and
state identity preserve the running SwiftUI host. Renaming the screen
or state property starts a new host. Stop ends the session. A failed
compile leaves the running guest untouched. The newest requested edit
wins if builds overlap. This is a local experiment with trusted input.

### Build and test

Run from the Shaker checkout with an ARM64 Linux Swift toolchain and its
matching WASI SDK (tested with Swift 6.4.2). Set `WASI_ROOT` to the folder
containing `swift-sdk.json`, `WASI.sdk` and `swift.xctoolchain`. Set
`FTLS` to a checkout containing the commit pinned in
`tools/shaker/ftls/Stage.swift`. Put the matching Swift tools and
wasm-ld on PATH. Node needs playwright-core and Chromium. Set `NODE_PATH`
and `CHROMIUM` if they are outside the default search paths.

```sh
bazel build -c opt //web/shaker_web_application:shaker_web_application_site \
    //apple/shaker_ios_application:shaker_sdk
work="$(mktemp -d)"
swiftc -parse-as-library shared/compiler/*.swift tools/shaker/ftls/Stage.swift -o "$work/stage"
"$work/stage" "$WASI_ROOT" bazel-bin/apple/shaker_ios_application/shaker_sdk \
    "$FTLS" bazel-bin/web/shaker_web_application/shaker_web_application_site "$work/site"
node tools/shaker/ftls/check.cjs "$work/site"
```

Stage reads FTLS commit `87b01e804ed6beb7c6b4918ef9e36b419295f5ba`
from the local checkout with `git archive`. It creates six files under
`$work/site/ftls`, served from the same origin as the page.

| Files | Source |
| --- | --- |
| `ftls.wasm`, `compiler.js`, `worker.js`, `live-view.js` | The pinned FTLS `Tools/BrowserWorker/Check.swift` builds and tests the optimized compiler and stages the Worker scripts. |
| `host.wasm` | Stage compiles and links Shaker's `tools/shaker/ftls/Host.swift` once with the Shaker SDK and the same frontend and linker arguments as a project. |
| `shaker.js` | Stage copies the adapter from Shaker's `tools/shaker/ftls/`. |

Serve `$work/site` locally for manual use. Nothing is published and
no compiler service is needed.

The Chromium check uses [the TapState fixture](../tests/fixtures/swiftui/TapState.swift)
from the checkout. It exercises the web shell, rapid
taps, compatible and incompatible edits, a bad edit and recovery,
an absent bundle and stock selection. It checks that stock requests
no FTLS assets and FTLS requests no prebuilt template, stock Worker,
toolchain or compile service.

To check stock compilation as well, copy the matching packaged
`toolchain/` into the staged app beside `index.html`. Leave out prebuilt
templates. Run `node tools/shaker/ftls/check.cjs "$work/site" --stock-counter`
with gzip on PATH. A separate Chromium context runs the same Swift source
through the stock browser compiler, linker and host. The check requires
the compiler and linker requests and a working button in both runs.
It sums the unique compiler assets requested, counting existing gzip
files at their packaged sizes and using `gzip -6 -n` on other files.
FTLS includes its prelinked host. Shared application assets, repeated
requests, headers and transport overhead are excluded. This estimates
the compressed first-build payload. The page initially probes the
stock manifest and fetches the full compiler only on demand.

## Living Typography

Open **Examples** in the sidebar and choose **LivingTypography** from
**Choose Product**. Choose **Run Product** and watch the
sphere drift through the text. Drag and release it to give it a push.
Choose **Pause** to read or place it by hand, then **Resume** to start
it moving again. **Edit text** holds the sphere still while you type in
the editor above the spread. **Done** returns to the previous motion setting.
Narrow screens use one column. **Next** and **Back** turn the page and
pause the motion.

Edits to the article during a run last for that run. To keep your own
article, stop the project, edit `article` in the project's Swift source,
and run again. The sample adapts [ZeroKit's Living Text lab](https://github.com/OskarGroth/ZeroKit/blob/4966070b5ba759eb63e158c43121865d7001c4cf/Sources/ZeroKitShowcase/Labs/Lab10_LivingTextAndXRay.swift).
It estimates word widths in ems and draws the orb with gradients. The
[MIT notice](../THIRD_PARTY_NOTICES.md) is also in the editable source.

To try the sample on WebGPU, choose **Settings → Project renderer →
MetalRenderer** before Run. For a one-page override, append
`?ISO_SHAKER_TEMPLATE=Living%20Typography&ISO_SHAKER_EDIT_PROJECT=Living%20Typography&projectRenderer=webGPU`
to the Shaker URL. This opens the existing project of that name or
creates it when missing. It preserves your code and saved renderer choice.

## Comparing renderers

In a host with Isomer renderer preferences, open Settings from the leading
gear in the sidebar. The Shaker renderer section shows the active path.
Select MetalRenderer and reload the page or restart the Android process.
Open Settings again to confirm the active name, then switch back to DOM
or Jetpack Compose and repeat. Hosts without both paths omit the section.

The web launcher and the URL printed by the development compile server
both omit the renderer query. Remove any old `?renderer=react` bookmark
override before testing a saved choice. Reloading with a query keeps the
override active even after changing Settings.
A browser with WebGPU can use `?renderer=webGPU` or `?renderer=dom` for
one launch. Android accepts `--es renderer openGL` or
`--es renderer jetpackCompose`. Open Settings during an override, make
no edits and relaunch without the override. The saved choice should return.
The WebGPU shell uses a plain text editor. Both web renderers show the
project in the run cover described below.

The **Project renderer** setting takes effect on the next Run. It defaults
to DOM. The page can override it with `?projectRenderer=webGPU` or
`?projectRenderer=dom` independently of the shell's `renderer` query.
Without WebGPU the project falls back to DOM. Check the run log with
`window.__shakerHost.logs()`. The same compiled Wasm project runs in
both modes. MetalRenderer draws the project's tree on a separate canvas
using the page's Wasm host and WebGPU device. Stop releases that surface
and the next Run starts with an empty tree.

On Apple platforms, open Shaker → Settings on macOS or the sidebar
gear on iOS. The project renderer picker appears when the linked WasmView
supports GPU drawing and a Metal device is available.

On a device with Metal, Settings also shows
**Shaker renderer**. Choose MetalRenderer, quit the process and reopen
it. Check **Running with** in Settings, then repeat with SwiftUI. Closing
only the Mac window keeps the current process and renderer. Launch once
with `ISO_SHAKER_RENDERER=component` or `metal` to override the choice
without changing what the picker shows. Verify the saved choice returns
after a plain launch.

The Apple apps build the same shell sources against SwiftUI and Isomer's
portable implementations. Both builds use ShakerServices,
the same project files and the system Keychain. The compiled shell uses
the monospaced TextEditor. The native host still presents project runs
and web previews and handles the Mac menu commands.

Verify New Project and Run from the menu, edit and save a multiline
source file, and reopen that project under the other renderer. Use a
synthetic project without credentials. Confirm the web preview opens and
dismisses and that the project renderer setting survives this round trip.

Run the 2048 project with SwiftUI, then choose MetalRenderer and run
again with the same engine. The selection applies at the start of each run.
Check the project renderer in the host log. The process environment variable
`ISO_SHAKER_PROJECT_RENDERER=component` or `metal` overrides the
saved choice for automation.

The iOS `testPlaySelected` probe keeps the shell on SwiftUI so XCUITest
can find Run. Set `--test_env=ISO_PROBE_RENDERER=metal` (also accepts
`gpu`) or `--test_env=ISO_PROBE_RENDERER=component` (also accepts
`swiftui`) to choose the project's renderer. Omit the flag to follow the
saved project choice. Check the host log for the project renderer after
launch. Neither override changes the saved settings.

## One Shaker

The web app and native shells share the SwiftUI project sidebar, editor,
Settings, build diagnostics and run controls. The browser editor
uses a text area over highlighted Swift. Earlier projects can have a saved
conversation. Choose **History** to read it. Editing and saving Swift leave
that history intact. The MCP Setup pane explains how to connect on desktop. The browser never starts an MCP listener.

The **run cover** on the web hosts a `RunSurface` in a `fullScreenCover`.
The DOM and MetalRenderer hosts pass its element to `window.isoSurfaceMount`.
The runner mounts the project there. Browsers with a coarse pointer show
a Stop bar above the project so touch users can leave; Esc works too, and
a shake does nothing there. Stop reports
`"stopped"` through the surface to dismiss the cover. Without a mounted
cover the runner uses a separate overlay that always shows the bar.

To check either shell, run 2048 in a touch browser. Swipe the board
(iOS's Safari must not ask for motion access), then Stop. Verify that the
editor returns. Run it again
and check that exactly one Stop button is visible and still dismisses the
project. With a fine pointer only, check that Esc returns to the editor.

**Shake**: the run cover is left by Isomer's `.onShake` in the apps (iOS's
shake gesture, Android's accelerometer), not on the page
(`leavesRunOnShake`, PlatformAdaptations.swift): iOS's Safari would ask
every reader for motion access at their first tap. A run's own shakes are a platform
service, `DeviceMotionService.nextShake() async throws` in
`shared/platform_services` (installed separately, like the image picker):
UIKit's `motionEnded` on iOS (`NativeDeviceMotionService`), `devicemotion`
on the web (read, and Safari's permission asked for at the next touch, only
once a run waits for one; `window.__shakerShake()` for tests). Shaker's own
`Shake.swift`, a `nextShake` loop over that service, went with isomer 0.69.

**Renderer setting (2026-09-10; removed in 0.38, one renderer a platform: what follows is history).** Settings on both Shaker apps carry the
shared `RendererSettingsSection` (shaker_ui/RendererSettings.swift): the
platform's component-system renderer (SwiftUI / React) or the self-drawing
SwiftGPU renderer over its GPU (Metal / WebGPU), stored through the
`PreferencesService` (`renderer` = `native` | `gpu`). Web: `index.html`
boots with `rendererName: "webGPU"` when set, on the next refresh (under
WebGPU the DOM-only host views — the highlighted editor, the run surface —
degrade: the editor becomes a `TextEditor`, runs fall back to the runner's
own overlay). iOS: `WasmView(renderer: .gpu)` draws the user's next run
with `GPUTreeView` (`apple/libraries/gpu_tree_view`: SwiftGPU over Metal
in a UIView, one live instance at a time since the core's `Runtime.shared`
is a process singleton). A
self-drawing host must tell the reactor before it starts —
`iso_hot_configure("navigation", "drawn")`, which `WasmFeatureRuntime`
sends when `drawnNavigation` is set — so it emits pre-expanded drawn chrome
(a `DrawnNavBar`, scroll-injected titles) instead of `navstack` host views
the GPU renderer cannot expand; the override survives the reactor's own
`Renderer.bind` at start. Two more fixes for this path: the decoded-tree
draw (`Runtime.drawTree`) now resolves the color scheme
(`setSystemColorScheme` alone left the palette light — white text on a
white window), and `WasmViewModel` buffers patches that arrive before a
consumer attaches (the first full tree lands when the bundle loads, before
the UIView exists). Verified on the simulator: the Pokédex's loading screen
drawn by SwiftGPU over Metal in dark scheme (`--test_env=ISO_PROBE_RENDERER=gpu`
on the play probe; `ISO_GPU_TREE_DEBUG=1` dumps the decoded tree). The
renderer line-up is now: native (SwiftUI / Compose / React) + GPU (the one
SwiftGPU renderer with Metal / OpenGL / WebGPU bound at the SwiftGPU level)
on iOS, Android and the web; GPU only (DirectX / OpenGL) on Windows and
Linux. The starter UIKit renderer and Android's classic-Views renderer were
deleted the same day.

Core additions for this: `fullScreenCover` (a sheet flagged `cover` on the
wire — the whole screen on the web, a real `fullScreenCover` on the iOS
native host), `TextEditor` (a container-filling editor: a full-height
`textarea` / SwiftUI's `TextEditor`; `mono` rides the wire for monospaced
fonts on text and fields), `ToolbarItemGroup` (every button its own bar
item; `.accessibilityLabel` → `aria-label`), `confirmationDialog`,
`navigationBarTitleDisplayMode`, and parity no-ops
(`interactiveDismissDisabled`, `presentationDetents`, `textSelection`).
Nested presentations now stack correctly (an alert inside a cover draws
above it) and alert actions sit side by side.

## Pieces

- **The app** uses the shared SwiftUI shell and the page’s local file
  service. A project keeps its Swift source alongside any old history.
  Its bundled examples come from the same files as the iOS app.
- **The host service** compiles in a Web Worker and starts, stops and
  inspects a running app. It reports the local compiler status to Settings.
  It does not manage model accounts or read stored provider credentials.
- **Compile worker** (`compiler_worker.js`) runs Swift and the WebAssembly
  linker in the browser. The site bundles the local compiler, its resource
  directory and the SDK archives. If the compiler cannot load, the editor
  keeps the source and offers Retry. A static site never sends source to a
  compilation server.
- **Run surface** (`hot_runner.js`): `hot_host.js` — the generic `iso_hot`
  browser host, shipped at the site root beside the ffi runtime it imports —
  mounts the reactor into the app's run cover (or its own overlay with a
  Stop bar when none is up) and records the run log. One run loads at
  a time, and each has its project's own keychain (`run_services.js`),
  fixed as it starts.

## Developing

Start the loopback development server below to opt in to compiling standalone
App.swift projects with your computer’s Swift toolchain. Only this server
adds the development worker to its response, without modifying the site on
disk. Changing a URL parameter or preference cannot turn it on. Folder files
and scene builds always use the browser compiler, even on this server.

    bazel build -c opt //web/shaker_web_application:shaker_web_application_site \
                //apple/shaker_ios_application:shaker_sdk
    tools/shaker/dev_compile_server.py \
        --site bazel-bin/web/shaker_web_application/shaker_web_application_site \
        --sdk bazel-bin/apple/shaker_ios_application/shaker_sdk \
        --output-base "$(bazel info output_base)"        # http://127.0.0.1:8090/

For headless verification, `node tools/shaker/cdp_shot.js <url> <out.png>
[wait] [w] [h] ["x,y;x,y"] [type] [postWait]` (env `CDP_PRE_EVAL="<js>"`
is awaited first — drive the page into a state: open a sheet, start a run)
drives headless Chrome over
CDP (Node's global WebSocket), clicks, screenshots and prints the console —
Chrome's `--screenshot` fires before the wasm app boots, so it cannot be
used. Verified 2026-09-08: the page renders, Run compiles the Counter sample
through `/compile` (17.8 MB reactor) and the overlay runs it.

## The site (`web/splash_web_application`)

The homepage runs in Isomer’s DOM renderer. Its SwiftUI views live in
`Website.swift` and `Articles.swift`. The site uses Isomer’s shared navigation
and responsive documentation browser. `site_pages` gives each guide, Swift
module and example an address and prerendered HTML. `site_docs` generates
the searchable API reference from Shaker’s public symbols. The showcase
uses Shaker renders and screenshots from `images/` and the shared app icon.

**Open Shaker** goes to `app/`. The native download guide points to the
latest published GitHub release. The home page shows Meridian, a living
room and ceramics. The **Examples** guides link to the source files for
the eleven products in the editable package. **Quick Start** walks
through changing the caption in 2048 and running the saved files.

Release proof includes the homepage at phone and desktop widths in light
and dark mode. Run `node tests/e2e/homepage.cjs <site>` with Chromium and
Playwright to check navigation under `/shaker/`. Pass the unpacked directory
containing `index.html` and `app/`.

Two phone reports fixed 2026-09-10: the page could not be touch-scrolled
because `.overlay` / `.background` layers on the web were full-size
absolutely positioned divs that swallowed touches (the page's corner
pencil covered the whole ScrollView; wheel scrolling was unaffected) —
layer boxes are now `pointer-events: none` with only their content
interactive; and the self-drawing renderers (WebGPU here, Metal / OpenGL
elsewhere) laid a `NavigationSplitView` out as side-by-side columns at any
width — below 700 points they now show one column at a time, the sidebar
until a List selection advances to the content/detail (the same
selection-change rule as the semantic hosts), whose bar gets a Back to
the previous column (`Runtime.compactSplitBack`). Verified headlessly
under WebGPU (`CDP_CHROME_FLAGS="--enable-unsafe-webgpu --use-angle=metal"`
on `cdp_shot.js`, `CDP_INIT_SCRIPT` seeding the renderer preference,
pointer events dispatched on the canvas — `boot.js` now tolerates
synthetic pointer ids): sidebar → row tap → detail with Back → sidebar.

Under WebGPU the renderer setting itself could not be changed back: a
`.segmented` Picker drew as a pop-up list, and a presentation opened by
drawn chrome INSIDE a sheet (the list's popover) was appended while the
frame's presentation loop iterated a copy, so it never drew. The loop is
index-based now, `.pickerStyle(.segmented)` draws a real segmented
control (`DrawnSegmented`), drawn bar items are 44-point tinted pills
(`DrawnNavBar`), and `app/?renderer=react|webGPU` overrides the
stored preference as the way back. Verified under headless WebGPU on both
a tall viewport and a scrolled sheet at phone size.

Finite `.frame(minWidth:maxWidth:minHeight:maxHeight:)` bounds now ride
the wire (`minW/maxW/minH/maxH` params; the web renderer and the iOS
native host clamp the flexible frame) — before, only `.infinity` did, so
the page's 760-point column and the 400-point cards were full-width.
`combine_sites` (tools/wasm/defs.bzl) assembles the splash at the root and
Shaker under `app/` into `//web/splash_web_application:site`;
`bazel run //web/splash_web_application:serve` serves it (static only — the
development server opts standalone apps into host compilation).

**Build the published site with `-c opt`.** iOS Safari reported
"RangeError: Maximum call stack size exceeded" loading the (fastbuild)
front page on a phone, never in the simulator or on a Mac: JavaScriptCore
surfaces a WebAssembly native-stack overflow as that RangeError, iOS's
WebContent stack is far smaller than macOS's, and `-Onone` Swift frames
are large and deeply nested (every modifier hop is a real call). The
optimized build has a fraction of the stack depth per view; it is also
smaller and faster. Verified 2026-09-10 headlessly (Counter tap, 2048
board, Pokédex list over the network, all four pencils); on a phone it was
still to be confirmed then.

## The Swift source player

On Linux, `//web/splash_web_application:site` adds the player under
`play/` and each compiler at `runtime/ftls/<sha256>/ftls.wasm`. The
current player loads only its pinned compiler. Older hosted exports
can still load their original version from the same site. The other
site routes, including Isomer's scripts under `runtime/`, stay in place.
The packaging command below copies this whole tree. Other hosts still
build the original routes. The player reads the pinned
[FTLS revision](../web/remix/ftls.json) and compiles Swift locally in a
sandboxed browser worker. It supports [single-file games and SwiftUI views](remix.md).
The existing app at `app/` still ships its own full compiler.

Bazel builds the pinned FTLS sources with the Swift WASI SDK. It checks
all player paths and file hashes against
[pages.sha256](../tools/shaker_game/pages.sha256) before and after combining
the sites. A conflict with either player directory fails the build.
Review the exact changes to those files before updating the manifest.

The release job checks the finished archive and writes a full inventory
of paths, byte counts and SHA-256 hashes to `shaker-site.tar.gz.site.tsv`.
The changes since the previous release go into
`shaker-site.tar.gz.changes.tsv`. Both stay outside the website.
The check verifies the shared player files, the pinned compilers,
the guide and app entry points, the reviewed images and the exact
Examples ZIP from the build. It rejects captures and saved replays.

Site packaging preserves the published `/shaker/orbit/` address so players
can return to the same page with their local saves. The Swift staging tool
downloads the [v0.75.1 site archive](https://github.com/AttilaTheFun/shaker/releases/download/v0.75.1/shaker-site.tar.gz),
checks the archive size and SHA-256, and copies only the 42 files under
`orbit/`. It verifies each file against the [reviewed inventory](../tools/shaker_game/site-0.75.1.tsv)
before staging it and again inside the finished archive. A missing, changed
or extra file in that directory stops packaging. The app and its Examples
ZIP remain independent of this archived page.

For an offline proof or local package, set `SHAKER_SITE_0751_ARCHIVE` to
the absolute path of the original `shaker-site.tar.gz`. The same checks apply.
The archive must be 131,494,443 bytes with SHA-256
`94c228daf7cfc6405521664430c35c2ee02f727d42a4a3539d021dfa257609c3`.

To check a draft archive on Linux, build the site from its revision
and run the following commands.

```sh
bazel build -c opt //web/splash_web_application:site
site="$(bazel info -c opt bazel-bin)/web/splash_web_application/site"
bazel run -c opt //tools/shaker_game:release_inventory -- \
    --archive "$PWD/shaker-site.tar.gz" \
    --manifest "$PWD/tools/shaker_game/pages.sha256" \
    --examples "$site/app/assets/Examples.zip" \
    --baseline "$PWD/tools/shaker_game/site-0.75.1.tsv" \
    --report-prefix "$PWD/shaker-site.tar.gz"
```

To test the final layout in Chromium without publishing, install Playwright
Core and Chromium and run these commands on Linux. The test serves the
built files at the intended URLs through a local request handler.

```sh
bazel test -c opt //tools/shaker_game:pages_test //web/splash_web_application:site_imports_test
node tests/remix/Pages.cjs "$(bazel info -c opt bazel-bin)/web/splash_web_application/site"
```

## Publishing

The site is https://attilathefun.github.io/shaker/ (Shaker at
`app/`, at `playground/` until 0.60: that address sends its links on, with
their query and fragment), deployed to GitHub Pages by this repository's Build
workflow (its release job) from an asset of a GitHub release (isomer's,
at https://attilathefun.github.io/isomer/, until 0.47). No compiled output
goes into git: the site is about 115 MB with the in-browser toolchain, and
the compiler in it is built by tools/browser_toolchain from a Swift/LLVM
workspace no CI runner has. So the compiler is staged from this
repository's `compilers` release (tools/ci/stage_shaker_compilers.sh web), and the Build workflow's release
job packages the site and attaches it to the draft release it makes. By
hand, the same:

    tools/shaker/package_site.sh --toolchain-from <staged toolchain dir>
    gh release upload <tag> shaker-site.tar.gz

`package_site.sh` builds `-c opt //web/splash_web_application:site` and
`//apple/shaker_ios_application:shaker_sdk`, stages the toolchain
with `stage_bundle.sh` against that SDK and the Swift SDK's
`wasm32-unknown-wasip1` slice (from the module's output base), puts what the
page fetches in `app/toolchain/`, and writes `shaker-site.tar.gz`:
the site at the archive's root, dereferenced (Bazel's site is a symlink
tree), with a `.nojekyll`, every file under 95 MB. The compiler, the linker
and the macro plugins don't depend on Isomer, so they come from an earlier
toolchain (`--toolchain-from`: a deployed site's `app/toolchain`, `playground/toolchain` before 0.60, or
a directory `stage_bundle.sh` staged from a fresh compiler build); the
script unpacks them (the binaries' gzipped parts joined as the manifest
lists them, the plugins sliced out of `bundle.bin.gz` at the manifest's
offsets). The archive is about 90 MB; its largest file is
`swift-frontend.wasm.gz` (33 MB).

Publishing the release runs the Build workflow's release job, which downloads the release's
`shaker-site.tar.gz`, unpacks it and deploys it through Actions. The
archive is attached while the release is still a draft (alpha does); for a release published before
it (or to redeploy one) run it by hand: `gh workflow run build.yml
-f run=pages -f tag=<tag>` (no tag: the latest release). The repository needs Pages'
source set to "GitHub Actions", and a tag rule (`v*`) on the `github-pages`
environment: a release's run is on its tag, and the environment's default
rule lets only `main` deploy.

The browser keeps projects and preferences locally for the current
origin. Shaker preserves older conversations when it updates projects.
It leaves [earlier provider keys](shaker.md#upgrading-from-a-version-with-built-in-chat)
untouched. Changing domains or clearing site data can make local
projects unavailable.

Every URL in the site is relative, so it runs under Pages' `/shaker/`
prefix (or any other: it was `/isomer/` until 0.47). Verified 2026-10-19 by serving the unpacked archive
under `/isomer/` from a static server and driving it with `cdp_eval.js`
(Chrome, a fresh profile): the front page renders; in the Shaker the
in-browser toolchain is ready 1 s after the page loads, the Counter compiles
in 2.0 s (1.3 s again), runs, and a tap reads "Tapped 1 times"; the Pokédex
(`@Observable`: the macro plugins) compiles in 2.4 s. Every request stayed
under `/isomer/`, none to `/compile`.

Before 0.35 the site was published as committed files in a Pages repository
of its own, removed in 0.35. The hot-reload demo feed
(`publish_hot_reload.sh`: `versions.json` and its reactors) can be served
from any static host; the Shaker takes its URL in the hot reloader.

## Tests

`bazel test //web/shaker_web_application:smoke --test_output=streamed`
(manual, local: needs Chrome + the host toolchain) serves the site
with the dev compile server and drives the page's dev hook
(`window.__shakerHost`). It builds the Living Typography source in the
bundled Examples archive and exercises its animation and editing controls.
`tools/browser_toolchain/test_wasi_shim.mjs` checks the driver's WASI shim
with a C probe; `test_driver.mjs` runs the whole compile under Node against
a staged toolchain directory once swift-frontend.wasm exists.

## The in-browser toolchain (done 2026-09-09)

`tools/browser_toolchain/` (README there) cross-compiles swift-frontend and
lld to `wasm32-wasip1`: swift-frontend.wasm 97.6 MB (31 MB gzip), wasm-ld
34 MB (12 MB gzip). `stage_bundle.sh --frontend … --linker … --slice
<swift SDK wasip1 slice> --sdk <shaker_sdk> --out <dir>` stages the
bundle the worker loads: `manifest.json`, `bundle.bin.gz` (the pruned
resource dir, sysroot subset and Shaker SDK — 91 MB raw, 21 MB gzip —
sliced by offsets into the MemFS), and the two binaries gzipped, split into
<90 MB parts when needed. Copy those into `<site>/app/toolchain/`
(`tools/shaker/package_site.sh` does). Verified in headless Chrome: the
worker streams-compiles the frontend from the Cache API (Chrome's code cache
makes later loads instant), the Counter compiles in ~1 s and re-compiles in
0.5 s, links with wasm-ld.wasm, runs in the overlay, and `tap` reads
"Tapped 1 times" back — with no compile server involved. User code's
Foundation is Isomer's, from the Shaker SDK; since 2026-10-12 macros
compile too (`@Observable`: tools/browser_toolchain/README.md "Macros").
