# Headless Shaker

Build `//:shaker` with Bazel or use `swift build -c release --product shaker`. The commands below use the resulting executable on PATH. Run `shaker --help` to see the commands and `shaker render --help` for image controls. Scene commands print JSON. Command errors go to standard error with a nonzero exit status. Opening a document does not execute its source files.

To [run a media tool](wasm-tool.md#run-a-built-in-tool), use `shaker tool list` for JSON describing the tools and `shaker tool run` to write a new file. The latter prints its path and, for sound reconstruction, the waveform match. The same guide covers processing one asset over MCP and editing an active recipe in a desktop window.

To generate a project from a standalone Swift package, try [ReadingRoom](../tests/fixtures/ReadingRoom). It imports Furniture, accepts named inputs as JSON and can merge a Swift revision with an existing project.

## Reproduce the falling vase

```sh
shaker create countertop -o start.shaker
shaker validate start.shaker
shaker inspect start.shaker --path vase --geometry
shaker render start.shaker --focus vase --isolate --angles 4 -o study.png
shaker simulate start.shaker --push vase --steps 120 -o after.shaker
shaker export after.shaker -o fragments.glb
```

Save this array as `mass.json` to change the rigid body from 0.65 kg to 10 kg.

```json
[
  {"set":{"path":"vase","field":"system.Physics.RigidBody.mass","value":10}}
]
```

```sh
shaker edit start.shaker --edits mass.json -o heavy.shaker
shaker simulate heavy.shaker --push vase --steps 120 -o steady.shaker
```

The original vessel hits the floor and breaks. The heavier one stays on the counter under the same impulse. Each step is 1/120 second. A simulation outputs a still with the authored camera, omits the clip, and prints contact events with energy in joules. See [dynamics](dynamics.md) for supported collisions.

## Agent contract

* Use `create blank` for an empty scene or `create vase` for a lit object study. Try `create livingRoom` for a [furnished interior](furniture.md) and `create watch` for the [animated pocket watch](meridian.md). Files are UTF-8 JSON. See [documents](documents.md). An input path or edit batch of `-` reads standard input. An existing output requires `--overwrite`.
* `inspect` lists stable selection paths, local transforms, property identifiers, values, ranges, units, steps and system types. The optional geometry report includes local bounds, welded edge counts, area and signed volume. World bounds refer to the visible pose. `validate --closed` also checks hidden meshes. The edge checks cannot rule out self-intersections.
* `edit` takes an ordered array of ShakerDocument.Edit values. An invalid operation fails the batch before writing. Inspect a scene first to discover its editable properties. Editing a saved procedural profile requires its live compiler.
* `render` writes PNGs. Multiple angles append a zero-based suffix such as `-000.png`. Focus a subtree and use `--isolate` to hide other geometry while retaining the lights. Use `--bounces 1` with higher sample counts for indirect light. See [rendering](rendering.md).
* `export` includes supported animation or bakes a single pose with `--time` in seconds. See [glTF](gltf.md).

A Swift client can use the same code via ShakerAutomation's Template, Inspection, Preview and Simulation, together with ShakerDocument.Editor and ShakerGLTF.GLTF.

## Render a clip

`sequence` renders numbered PNGs at times `frame / fps`, starting at zero and ending before the duration. The frame rate accepts values from 1 through 240. Pass an output name such as `shot.png` for the file prefix. The output directory must exist. Use the same render options for each part of a job. The command checks the entire requested range for existing outputs before rendering, unless you pass `--overwrite`. Each frame is saved separately. If interrupted, check the last PNG and resume with `--first` and, optionally, `--frames`. The JSON report gives the endpoints, count and frame rate. See [Meridian](meridian.md) for a worked example.

A Swift agent can call `FrameSequence.render` with a throwing image consumer or query individual frames with a shared `MeshCache`. Scenes with a camera track interpolate their target, distance and orientation. The track may also animate the field of view, aperture and focus. glTF supports translation and rotation with a fixed field of view. Use `--no-camera` for animated exports with a changing field of view or export a single pose with `--time`.

## Light a product shot

```sh
shaker environment start.shaker --map softboxes --yaw 30 --intensity 0.7 -o lit.shaker
shaker render lit.shaker --focus vase --isolate -o product.png
shaker environment lit.shaker --map none -o reset.shaker
```

Pass a Radiance `.hdr` file to `--map` to embed your own [lighting](rendering.md#environment-lighting). The output remains self-contained.

## Record a shot without replacing an entire clip

For a document with an animation, pass the following edit array to `shaker edit`. It adds a horizontal move at two seconds. The first key on a new channel captures the object's base value at zero unless the edit itself is at zero. A second edit at the same time replaces that key. Omit `value` to remove it.

```json
[{"key":{"path":"vase","target":{"property":{"_0":"position.x"}},"time":2,"value":0.47}}]
```

A Swift client can use `Edit.keyCamera(time:camera:)` to insert a camera pose or remove it with nil. See [recording a shot](studio.md#record-a-shot) for the matching controls.

## Files, directories and Git

Run `shaker project .` to identify the selected entry and the nearest enclosing
Git checkout. The CLI recognizes regular repositories and gitfile markers
for linked worktrees and submodules. The marker is a discovery hint. Shaker
does not run Git, read credentials or use the enclosing repository as an edit
root. Use your normal Git tools to switch branches, review diffs and push.

For a selected package directory, `shaker project` reports `swift-package`,
the path to Package.swift and the sorted Swift files relative to that folder.
It reads the directory without running the manifest or fetching dependencies.
A file selection grants access to that file alone.

The optional `manifest` summary lists the package name, products, declared
dependencies and targets at the last scan. `products` keeps the declaration
order, followed by implicit executable products in target order. Each entry
includes its kind and local targets. `dependencies` lists package identities,
version requirements and referenced products. These are declarations in
the source and may differ from the versions installed by SwiftPM.

Refresh Files reads the saved manifest again. The CLI can list just the
local files for one product with `shaker project Examples --product Slalom`.
An unknown product returns an error so an agent cannot silently select the
entire package.

See [Examples](../Examples/Package.swift) and
[Reading Room](../tests/fixtures/ReadingRoom/Package.swift) for supported forms.
Use a single `import PackageDescription` and a literal
`let package = Package(...)` of up to 64 KiB. Names use ASCII letters,
digits, underscores or hyphens. The reader recognizes iOS and macOS
platforms, executable and library products, local package dependencies
and HTTPS dependencies with `from`, `exact`, `revision` or `branch`. A `target`, `executableTarget`
or `testTarget` may reference local targets by name and external products
by `.product(name:package:)`. Browsing uses conventional `Sources/Target`
directories or literal relative paths in `path`, `exclude` and `sources`.
The CLI omits dependency URLs and local paths. Line comments are fine.

For unsupported syntax such as computed declarations or plugins, the
CLI returns `manifestNotice` and the app still shows the files. The
summary narrows the selection to files Shaker has indexed independently
inside the folder. Browsing does not evaluate SwiftPM code, run plugins,
expand macros, run build scripts or resolve dependencies.
Apple's `swift run` and `swift test` execute the manifest. Use them only
with packages you trust.

Use the path to a self-contained Swift source inside the package for
`shaker run`, `shaker link` or `shaker mcp`. Directory selection skips
`Package.swift` and versioned SwiftPM manifests. If you explicitly open a
manifest with MCP, only inspection and revision-checked editing are available.

The Linux app shows files containing null characters as read-only and
marks each null with ␀. This keeps hidden characters visible when reviewing
a file. Other UTF-8 files can be edited past the old 1,000-byte limit.

Other directories can contain Main.swift or Scene.shaker, or a single visible
Swift or Shaker file with a different name. Select a file explicitly if the
choice is ambiguous. Scene commands also accept a directory that resolves
to a scene. They ignore Swift files when selecting a scene, so Main.swift and
Scene.shaker can live together. They never execute Swift.

```sh
shaker project Games/Vase
shaker validate Games/Vase
shaker edit Games/Vase --edits mass.json --in-place
git diff -- Games/Vase
```

The last command in Shaker reads the original scene before accepting the
edit batch. It checks for an external change before writing the replacement
atomically. On Linux and Apple platforms, Shaker takes a nonblocking
advisory lock on the file during the check and replacement. A competing
Shaker save stops if the file is busy or has changed. Refresh and review
the latest version before retrying. Git and other editors can ignore this
lock. Use separate Git worktrees for concurrent editing or `-o copy.shaker`
to preserve a separate copy.

The operating system releases a local lock when the last descriptor closes,
including when a writer exits or crashes. There is no lock file to remove.
If a filesystem refuses the lock, Shaker reports that it could not lock
the file and leaves it alone. In the app you can retry or keep a local
copy. On network volumes and in iCloud, a successful lock may coordinate
only processes on this device. Use separate checkouts and reconcile through
Git when editing on multiple devices.

## Edit a Swift file in a checkout

On Mac, choose **File → Open…** (⌘O) and select the folder containing
`Package.swift`. **File → Open Swift File…** opens just one file, even
if you pick the manifest. On iPhone or iPad, use **+ → Open…** to select
a package folder. On Linux, open the folder button in Projects and enter
an absolute path. Use **Files** to return to the package list.

The editor works in place. It skips hidden directories, generated output
and symlinks. After adding files or switching branches, use **Refresh
Files**. On Mac, Control-click the active package to find this action.
Opening a checkout never runs its manifest, Git hooks or build scripts.

### Autosave and recovery

Shaker saves after a short typing pause. Agent edits, Undo and Redo
trigger a save without that delay. A successful editor operation means
the draft changed. Check for a save error before relying on the file
on disk. Shaker never commits to Git.

- An unmodified buffer picks up outside changes. If you’ve also edited
  the file, autosave pauses. **Review Disk Copy…** offers **Reload from
  Disk** to discard your edits, **Save My Edits** to keep a recovery
  copy of the other version and replace it, or **Keep Editing** to
  defer the choice.
- If the file becomes read-only, fix its permissions and use **Retry
  Save**. On Mac, **Save a Copy…** keeps a separate file. On iOS and
  Linux, **Keep My Edits as a Local Project** saves a separate copy in
  Shaker. File providers may allow reading but refuse replacement.
- On Mac, switching files, closing the window or quitting normally
  completes pending saves without a prompt. If an edit cannot be saved,
  cancel Close or Quit to keep working. **File → Show Recovery Copies
  in Finder** opens the backups made before autosave. These preserve
  the starting file and can cover several edits. Keep long-term history
  in version control.

Autosave checks the original bytes and uses the same advisory lock and
atomic replacement as the CLI. Git and other editors can ignore the
lock. Avoid switching branches during a save.

### Preview and Run on Apple platforms

Choose an executable in the toolbar. A library can be browsed but has
no Run action of its own. On Mac, use **View → Show Preview** (⌥⌘Return)
for an inline preview and **Project → Run** (⌘R) for the app in its own
window. Use **Show Inspector** (⌥⌘I) in that window or **Project → Stop**
(⌘.) to close the running app. On iPhone and iPad use the preview and
Run buttons. Choose **File → Export…** on Mac to
[export the project or a build](project-export.md).

On Mac, choose **File → New Project…** and select the **SwiftUI App**
template. Open `Sources/MyApp/App.swift` and click **Resume**. Add a
second preview at file scope and choose it in the preview picker.

```swift
#Preview("Evening") {
    Text("Good evening")
}
```

The editor accepts `#Preview { … }` and `#Preview("Name") { … }` with
plain names. Preview traits, interpolated names and `@Previewable` are
unsupported. The selected preview uses declarations from the same target.
Run uses the app’s `@main` entry and omits preview blocks.

The bundled compiler builds supported SwiftUI source as WebAssembly,
either from a standalone file or from one executable target with up to
256 files and 4 MiB of Swift source. It never fetches dependencies.
The [Examples package](../Examples/README.md) pins the exact Shaker
GitHub URL at 0.74.1 for the bundled compiler. Existing projects pinned
to 0.73.1 or the original template revision can also run offline. For
other dependencies, multiple local targets, resources or unsupported APIs,
use SwiftPM in a trusted checkout. For example, [Design Workshop](design-workshop.md)
uses the Shaker release that created it for building its library with SwiftPM.

For a multi-file app, choose **2048** in the [Examples
package](../Examples/README.md) and press ⌘R. Try changing the text in
`Sources/Game2048/Game2048.swift`, wait for the edit to save and run
the product again. You can also [edit one file with a local
agent](mac-agent.md).

## Edit together in a desktop window

On Mac or Linux, open **Settings → MCP Setup**. On Mac you can also use
**Project → MCP Setup…**. If Shaker asks for the SwiftUI renderer, choose
it under **Rendering** and reopen the app.

- **Allow Editing** lets local apps running as you read and edit the
  active Swift file, including unsaved changes. Shaker autosaves those
  changes. This permission starts off and stays on across projects and
  launches until you disconnect.
- **Allow Editing & Preview** also lets a client build and interact with
  supported SwiftUI screens in the FTLS preview. Neither permission lets
  the client launch the product window, export a build or publish it.

For a desktop client with STDIO, use **Copy Command** for the app’s
executable path and **Copy Argument** for `--mcp`. This connects to the
running editor using a private endpoint file in application support.
[The CLI server](#connect-an-agent-in-a-local-checkout) uses different
arguments and operates on a checkout independently.

For Streamable HTTP, use **Copy URL** and **Copy Token** in MCP Setup.
Paste the token only into a trusted client’s bearer token field. Copying
puts it on the system clipboard. Keep it out of chat, logs, source code
and URLs.

Keep the connection open across file switches. Inspect the new file
before editing. Closing a file or hitting a disk conflict detaches it.
**Disconnect and Turn Off** revokes access across projects. Quitting
ends the current connection. If access remains on, the next launch uses
a new address and token. Restart the client connection.

### Editor tools

- `inspect` returns the active filename, an opaque revision and up to
  8 KiB of source. Pass `nextCursor` as `cursor` to continue. Changing
  the text or switching files invalidates the cursor and revision.
- `replace_source` takes the revision, a unique literal `match` and
  replacement `source`. For example, send `"match": "count += 1"` and
  `"source": "count += 3"`. Omit `match` only to replace an entire file
  that fits on one page. A stale revision or ambiguous match leaves the
  text alone. Each change is one Undo step. Both the old and new source
  must fit the 8 MiB undo budget. Use the returned revision for the
  next operation.
- With preview access, `run` takes the revision and builds one
  self-contained SwiftUI screen of at most 64 KiB. Try the [tap counter](mac-agent.md). This preview shows labels and buttons with simplified
  layout and styling. Pass `reset: true` to start over. A build failure
  leaves the previous screen interactive.
- `tap` takes the latest preview token and button ID. If someone presses
  a button in Shaker, get the updated token from `inspect` under `active`.
  Check the screen’s revision before assuming it reflects the draft.

An editing-only change can be saved without running. Review the source
before choosing **Resume** for a SwiftUI `#Preview`. Changing files,
disconnecting or relaunching Shaker leaves a pending review in place.

### Edit one visual field over desktop MCP

Pass `{"view":"editors"}` to `inspect` without a cursor. The result contains
the active basename, revision and an `editors` array. Each entry includes
an instance ID, name, line, Swift model type and its editable fields.
For example, the desktop client might see this field on `site-1`.

```json
{"name":"radius","type":"Double","value":"0.6","minimum":0.3,"maximum":1.4,"overridden":false}
```

Use the exact site ID and revision from that response. To set the radius
of this instance alone, pass the following arguments to `replace_source`.

```json
{"revision":"<current revision>","site":"site-1","field":"radius","value":"0.75"}
```

Send values as JSON strings, including numbers and Booleans such as
`"true"`. For a Swift string field, send the plain text and let Shaker
escape it. To keep the current value even when the model default changes,
replace `value` with `"pin":true`. To restore inheritance, use `"clear":true`.
Supply just one of `value`, `pin` or `clear`.
Omit both `source` and `match` for a field edit. Setting the current value
or clearing an inherited field returns `changed: false` without a write.
After a change, inspect again before addressing another field.

This view only includes supported `#Editor` instances whose `@Editable`
model is in the active file. It reads the current draft, including unsaved
changes, and never loads another file or runs the editor. The view accepts
up to 1 MiB of Swift, 128 fields and 32 KiB of names, labels and effective
values. Use ordinary paged inspection for other files and larger views.
An edit updates the instance in Swift, preserves the shared default and
follows the same revision, Undo, autosave and preview review rules as a
source edit.

## Connect an agent in a local checkout

For a client that launches MCP servers, set its command to the absolute
path to the shaker executable and its arguments to `["mcp", "/path/to/project"]`.
Shaker accepts newline-delimited JSON-RPC on stdin and writes only protocol
replies to stdout. Start a new process for a different project. A folder
with both Main.swift and Scene.shaker needs an explicit file here.

For a long-running local process on Linux or macOS, provide a freshly
generated random bearer token through the environment of the server and
client. Keep it out of source files, shell history, logs and URLs. Use
32–256 printable ASCII characters without spaces for `SHAKER_MCP_TOKEN`.

```sh
shaker -d -p 8420 /path/to/Scene.shaker
```

Leave this process running in the sandbox. Connect to
`http://127.0.0.1:8420/mcp` using Streamable HTTP with the token as a
Bearer authorization header. The server processes one request at a time,
requires a JSON POST with Content-Length, rejects browser origins and
does not offer SSE. Do not expose it to a network. Stop with Ctrl-C.
Use a trusted local checkout with normal filesystem permissions. The
server cannot protect against another process racing filesystem changes.

Call `inspect` first. Its text result contains JSON with an opaque revision
and either the Swift source or a scene inspection. Pass the revision to
`replace_source` along with the full new Swift source, or to `edit` alongside
the scene edits array. Reinspect after changes. Resolve conflicting edits
before resubmitting. A scene also offers `render` for a PNG and `export_glb`
for a binary model resource. These tools operate only on the selected
entry. Scene tools and source edits never run Swift or perform Git operations. Launch the CLI
directly for creation and run Git separately to review and commit changes.

If the daemon restarts, call `initialize` again and inspect the new revision
before editing. A session accepts one JSON-RPC object per request. Both
transports support 2025-11-25, 2025-06-18 and 2024-11-05.

Scene edits cannot change embedded Swift files. Node paths identify objects
inside the scene. Texture and environment data are inline. Each preview or
GLB export runs in a child process on a snapshot of the document. If it
takes longer than 15 seconds, Shaker stops the child and returns a tool
error. For larger jobs run the one-shot commands directly.

## Run a Swift game locally

On Linux, build the CLI with `bazel build -c opt //:shaker`. The executable
contains FTLS and WasmKit. It can run a single Swift file implementing the
Shaker V1 game interface, including Slalom. The SwiftPM build of the CLI
supports scene commands, Swift editing and built-in media tools, but lacks
the game runtime. Neither build falls back to LLVM to run a game.

```sh
shaker run tests/remix/fixtures/Slalom/Main.swift --start --frames 90 --x 180 -o gate.png
```

The command prints JSON with eight state values, the final drawing commands,
compiler time, reused function count and guest byte count. The optional
PNG is a 360 × 600 preview with solid pixel edges. Its path must be new.
The browser uses antialiasing, so compare state and drawing commands for
exact replay.

With MCP, open the same file, call `inspect` and pass its revision to
`run`. This explicitly compiles and runs the Swift. Call `step` with
`{"start":true,"frames":90,"x":180}` to play the same sequence, then
`render` to see the PNG. Use 0–120 steps at 60 Hz, one by default. Omit
`x` to release the pointer. Step batches only draw the final frame.

Use `replace_source` or your editor to change the Swift, then call `run`
with the new revision. The game keeps its eight state values. A failed
build leaves the edited file on disk. The last good game stays available
through `step` and `render`. Returned revisions identify the game that
actually ran. Restart the session to discard its state and compiler cache.

The CLI starts a child copy of itself with an empty environment. It feeds
the compiler up to 64 KiB of Swift, checks the generated Wasm before
instantiation and requires exact Float signatures. No guest imports,
linear memory, tables, start functions or WASI services are available.

On both macOS and Linux, each worker request has a five-second deadline.
Each exported call starts with 512 fuel units. Entering a function or
visiting a loop header costs one unit. Linux also caps the worker's
address space at 512 MiB, including the compiler, and preserves a lower
inherited limit. The macOS worker has no equivalent address space cap.
At the deadline, Shaker asks the worker to stop. After 100 ms it forces
any remaining worker to exit and waits for cleanup. A timeout or worker
crash discards the child. The host can reconstruct
the last game from its source and validated state in a new worker.

## Share from a native editor

On Linux, macOS and iOS, native links open [Shaker’s public player](https://attilathefun.github.io/shaker/play/).
To test a different player, set `SHAKER_PLAYER_URL` in the app’s launch
environment. The review identifies custom destinations. Only use sites
you trust with the source. A loopback address works on the same device.
An invalid override hides the share action. CLI and MCP still require an
explicit player address.

In the Mac or iOS package editor, open a self-contained source and choose
**Share Swift Source**. In a saved single-file project, look for **Share
Swift**. For a checkout on Linux, use [the CLI](#make-a-playable-link-from-a-local-file).
Manifests have no share action. Review the player
address and the entire saved Swift file. Check for private information,
including comments and embedded values. Hidden formatting controls appear
as escapes in the review. **Create Link** compresses the original bytes
locally and puts them in the URL fragment. No upload or login is required.
On Linux, use **Next** to review longer files. Create the link on the last page.
Anyone with the link can read the Swift. No assets, chat, neighboring files
or current game state go with it.

A change to the file before confirmation requires another review. Later
edits leave an existing link unchanged. Use **Open in Browser** to test
the recipient’s first run before sharing. The native share sheet does not
compile the project. The player supports Slalom and a subset of SwiftUI.

**Copy Link** puts the link on the clipboard. Some messaging apps truncate
long links. Above 64 KiB of Swift, Shaker offers a project-named file
instead. On Linux choose a destination folder without an existing copy.

### Verify a native link before release

Check the Pages deployment and verify that the live `play/ftls.json` and the new
Wasm at its hashed URL match the release inventory. If deployment fails,
rerun the Pages job for that tag. Keep the previous compiler available for
existing exports. Reload a link opened during the update to get the new player.
The share sheet works offline and cannot tell which compiler a recipient
will load. Keep emitting `#swift=` until all supported readers accept a
versioned link.

Open `tests/e2e/Bonus.swift` as a file in the native app and copy its link.
Save the clipboard contents to a temporary text file. With Playwright Core
installed and `CHROMIUM` pointing at Chrome, run the check below against
the staged site. It routes requests to local files and tests error recovery,
the same page after a simulated deployment and reload, state after a remix
and independent runs from both links. Append staged Pages roots from
0.68.1 or 0.67.1 to repeat the check with those exact releases.

```sh
bazel build -c opt //tools/shaker_game:pages
node tests/e2e/native-share.cjs bazel-bin/tools/shaker_game/pages /tmp/bonus-link.txt
```

## Make a playable link from a local file

Point the Bazel-built CLI at a trusted deployment of the matching Shaker
player. For example, if you serve the bundled player on loopback at
`http://127.0.0.1:8080/play/`, try these commands.

```sh
shaker link tests/remix/fixtures/Slalom/Main.swift --player-url http://127.0.0.1:8080/play/
shaker mcp tests/remix/fixtures/Slalom/Main.swift --player-url http://127.0.0.1:8080/play/
```

The first command checks a fresh launch and prints JSON. The `url` contains
the entire selected Swift file in gzip format. No upload
occurs. No assets, sibling files, or game progress are included.
The recipient starts from the source's initial state. A loopback URL works
on the machine serving the player. To send a link to another device, supply
a trusted HTTPS player address accessible there. Avoid links that redirect.
The page can read the source, as can anyone who gets the URL. Review the file
before sending a link and keep private links out of logs and public issues.

The second command enables the MCP tool `source_link`. The same option
works with `shaker -d -p 8420`. Only the person launching the process can
set the player URL. Inspect the file, review the source, then call `run`
and `source_link` with the same `revision`. A disk edit invalidates that
revision. The separate fresh launch check leaves the live preview alone,
even if the program only works with previously saved state. Ask the
project owner before sending the link anywhere.

## Run a SwiftUI screen without a window

The Bazel-built Linux CLI recognizes an explicit `import SwiftUI` line.
It uses the pinned FTLS snapshot compiler and WasmKit. Try the tap fixture from the
checkout with two button presses.

```sh
shaker run tests/fixtures/swiftui/TapState.swift --tap "Tap me" --tap "Tap me"
```

The JSON includes the screen name, title, state, visible labels, and
buttons with decimal string IDs. The counter reaches two. Each `--tap`
takes a visible ID or a unique label. The command accepts up to 128 taps.
Each invocation starts with the source's initial values. Compiler time
describes the last operation, so a tap that reused the module reports zero.

For continuous editing, use MCP. Pass the inspected file revision to
`run`. The response contains the active revision, a `screen` object and
a `preview` token. Pass that token and a visible button's string `id` to
`tap`. Use the new token after each successful run or tap. A stale token
cannot trigger a different action. Compatible edits keep scalar values
by screen type and property name. A failed run leaves the last good
preview available. To discard its state explicitly, pass `reset: true`
with the current revision to `run`.

This path returns a semantic snapshot. It supports Int and Bool state
through FTV3.1. Collections and PNG rendering of screens are unavailable.
The guest has one fixed 64 KiB memory, no imports and no start function.
Each plan and tap runs in a fresh instance under the same worker deadline.
Only validated changes to the declared state cells survive. An unsupported
project returns a diagnostic without switching to another compiler.
