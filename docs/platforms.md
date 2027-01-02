# What stays platform-specific

The shared shell (`shared/app`) uses Apple’s SwiftUI on Mac, iPhone and
iPad and Isomer’s SwiftUI implementation elsewhere. Hosts supply services
through `ShakerHostService` and views through `ShakerSurfaces`. The tables
below describe the platform choices that affect the editor and runtime.

## The shell (shared/app)

| Where | Platforms | Behavior |
| --- | --- | --- |
| `App.swift`, `ProjectFileSheet.swift` | Apple and Linux | Apple uses system pickers and security-scoped folder access. Linux accepts an absolute path. Both read Swift package declarations without executing the manifest and share the autosave and conflict checks in `ShakerWorkspace`. |
| `MacShelf.swift`, `MacProjectList.swift`, `MacQuickOpen.swift` | macOS | The sidebar shows packages, source files and resources. The SQLite catalog tracks opened folders, bookmarks and the selected product and source. Open Quickly searches Swift file paths in the active package. |
| `MobileProjectShelf.swift`, `AppleProjectTemplate.swift` | iOS and iPadOS | The Projects menu opens folders in Files, manages recent packages and offers the same templates as the Mac. The editor switches between code and preview at compact widths and can show both at larger sizes. |
| `MacEditorClose.swift`, `ProjectFileSheet.swift` | macOS | Closing the editor and quitting the app use separate AppKit callbacks. Both finish pending saves and ask what to do if edits remain. |
| `ProjectBackup.swift`, `EditorAutosave.swift` | Mac editor and shared workspace | The Mac keeps a backup when upgrading the project library. Recovery copies made before autosave are separate. See [autosave and recovery](automation.md#autosave-and-recovery). |
| `PackageDirectory.swift`, `ProjectLibrary.swift` | Darwin and Linux | A live directory check holds an open handle. Saved references use inode and birth time, plus the volume UUID on Mac. Linux reads creation time using statx. |
| `DesktopEntry.swift`, `DesktopAgentAccess.swift`, `EditorAgentControls.swift` | macOS and Linux | [MCP Setup](mac-agent.md) controls a local server that follows the active Swift file. The isolated FTLS worker previews a supported SwiftUI screen beside the editor on Mac and above it on Linux. |
| `App.swift`, `ProjectFileSheet.swift`, `SourceLinkSheet.swift` | Apple and Linux | Swift source links share one reviewed file. Apple platforms use the system share sheet and file exporter. Linux supports copying links and saving larger files to a folder. |
| `PlatformAdaptations.swift`, `SourceLinkSheet.swift` | Linux | Read-only source is paged to keep long text responsive. Page boundaries preserve UTF-8. The link or file contains all saved bytes. |
| `AuditionEngine*`, `AuditionPiano*`, `AuditionKeyboard*`, `AuditionKeybed.swift` | Apple, Linux, web | The Audio Editor compares versions and records key presses as Swift notes. Apple uses AVAudioPlayer and AVAudioEngine, focused SwiftUI key events and independent UIKit touches. Linux uses SDL2 for playback and key events in the active audio panel. Web Audio and browser key and pointer events reach Swift through Isomer services. Only the web sets region IDs for routing events. Apple’s SwiftUI passes a stack ID to the controls inside it, replacing their individual IDs. Android and Windows retain the waveform preview. |
| `MediaEditorPreview.swift`, `LinuxWAVSelection.swift` | Linux | The Linux renderer does not present SwiftUI’s file importer. Enter a full WAV path and choose **Open** to review the recording before confirming the action. The panel reads one regular file up to 4 MiB and keeps the original unchanged. |
| `SlidePicture.swift`, `SlidePreviewLinux.swift`, `folder_picker.js` | Apple, Linux and web | Slide and document editors keep a bounded cache of display copies. Apple uses ImageIO thumbnails. Linux uses GdkPixbuf and the browser uses ImageBitmap to resample pixels until portable ImageIO supports downsampling. Closing the editor clears the cache. The project and its exports keep the original picture. |
| `SlidePreviewLinux.swift` | Linux | Resizing slide pictures in memory requires the GdkPixbuf runtime (`libgdk_pixbuf-2.0.so.0`) with PNG and JPEG support. If it is missing or decoding fails, Shaker leaves the resized preview unavailable and keeps the original picture unchanged. |

Settings uses a window on Mac, a sheet on mobile and the full window on
web and Linux. On Mac, the SwiftUI shell provides the package editor and
desktop MCP. If the Metal shell is selected, choose **Settings → Rendering
→ SwiftUI** and reopen Shaker to use the desktop editor.

In the Apple editor, opening a saved single-file app from the sidebar or
at launch shows the same editor as opening a package. Its Run button also
offers **Run on the web** in the context menu when the host supports it.
Returning to Projects on a phone keeps the list open until you choose a row.

### Presentation and input

- `App.swift` uses the system sidebar style on Mac and an inset grouped
  list elsewhere. Apple supplies the detail column’s navigation bar.
  Isomer needs a `NavigationStack` around the page. The shared
  `inlineTitle()` and `plainTextEntry()` helpers apply title mode and
  keyboard capitalization settings where available.
- `PlatformAdaptations.swift` uses the browser’s highlighted editor on
  web and a monospaced `TextEditor` when a host editor is unavailable.
  Web and Android install their run surface with Isomer’s
  `PlatformViewRepresentable`.
- `RunCover.swift` supports leaving a full-screen run by shaking the
  phone. The web player has Stop and Escape. Mac sheets specify a
  minimum size for content such as hosted web pages. Product runs in
  the Apple package editor use `RunningProject` instead.
- `shakerLog` writes to the unified log on Apple platforms and to
  standard output elsewhere. The platform tests read these streams.

## The Apple host (apple/host)

| Where | Behavior |
| --- | --- |
| `ShakerApp.swift` | Mac commands include **File → New Project…** (⌘N), **Open…** (⌘O) for a package folder, **Open Swift File…** for a single file and **Open Quickly…** (⇧⌘O). **View → Search Projects** (⌥⌘F) focuses the sidebar. **Reveal in Project Navigator** (⇧⌘J) shows the selected source. ⌥⌘Return toggles the preview. |
| `CodeEditor.swift` | A shared coordinator handles highlighting, syntax diagnostics and indentation. iOS wraps a `UITextView` with a keyboard accessory row. Mac wraps an `NSTextView` in an `NSScrollView` and supports the find bar (⌘F). |
| `ProjectCanvas.swift`, `ProjectCompiler.swift` | **Resume** builds a supported `#Preview` with the rest of the selected target. **Run** builds the app’s entry point. See [supported projects](automation.md#preview-and-run-on-apple-platforms). |
| `ProjectRunWindow.swift` | On Mac, **Project → Run** (⌘R) opens a separate window. **Show Inspector** (⌥⌘I) belongs to that window. Close it or use **Project → Stop** (⌘.). iOS presents the running product in a sheet. |
| `ProjectInstance`, `AppleRun.swift` | Folder builds, single-file builds and source previews get fresh isolated Wasm runtimes. Only an explicit Run of a verified saved library app uses its existing storage identity. The linked examples run natively. |
| `EditorGuestLaunch.swift`, `TimedEngine.swift` | An editor guest registers the Swift task executor without access to host services. If a required entry point is missing, the running window shows the launch error. |
| `WebViewEngine.swift` | The offscreen web view lives in a `UIWindow` on iOS and an `NSWindow` on Mac. |
| `ShakeRelay.swift` | On iPhone the relay distributes a shake to Isomer’s `onShake`, the running app’s device motion and the issue reporter. Mac has no shake gesture. |

## The compiler (apple/compiler, shared/compiler)

| Where | What | Why it stays |
| --- | --- | --- |
| `ToolchainCompiler.swift`, `EmbeddedCompiler.swift` | `ISO_SHAKER_EMBEDDED` (the iPhone's in-process compiler, a build setting), `targetEnvironment(simulator)` | the iPhone links swift-frontend and lld in, staged per SDK; the Mac runs the compiler it carries as processes |
| `ToolchainCompiler.swift`, `availability` | the Mac's message when its compiler is missing | the iPhone's other backends (the simulator's host toolchain) have their own messages |
| `BundledCompiler.swift` | `.exe` and `.dll` on Windows, `.dylib` on Apple platforms, `.so` elsewhere | the compiler's file names on each system |

## The desktop host (shared/desktop_host)

| Where | What | Why it stays |
| --- | --- | --- |
| `DesktopHost.swift` | `FoundationNetworking` | corelibs Foundation keeps URLSession there on Linux and Windows |
| `DesktopHost.swift`, `ShakerWasmLoader.swift` | the loader's `.exe` and the Windows or Linux WasmKit app | Windows paths, and each system's own host |

## ShakerWorld

[ShakerWorld](world.md) runs simulations, recordings, animation and audio
without a display. `Viewport.swift` adds cameras when SwiftUI and Metal are
available. On WASI, Isomer supplies the Metal surface. On Apple platforms
`AppleViewport.swift` also requires MetalKit and embeds an `MTKView` through
`NSViewRepresentable` on macOS or `UIViewRepresentable` on iOS.

## Headless CLI

The Bazel CLI includes the FTLS and WasmKit libraries. In
`Sources/shaker/GameWorker.swift`, `SWIFT_PACKAGE` keeps the SwiftPM build
usable without those dependencies. Its help and tool list omit game
execution. Linux and macOS ignore SIGPIPE when talking to disposable
workers and reset SIGCHLD so the OS leaves reaping to the CLI.
`PreviewProcess.swift` uses posix_spawn and waitpid on those hosts to keep
the child PID reserved until the last signal. Other hosts use Foundation's
Process. The loopback MCP listener uses Glibc on Linux and Darwin on
macOS. Other hosts use stdio. On Linux, the FTLS child limits its address
space with Glibc before reading source.

## Slalom

The SwiftUI app and the headless Linux SwiftPM executable use the same
course. `SlalomTests.swift` imports the testable Slalom executable under
SwiftPM. The Bazel test compiles the game sources into its test module
so the shipped library can stay optimized.
