# What stays platform-specific

Shaker is one shell (`shared/app`) compiled against Apple's SwiftUI
on the iPhone and the Mac and against Isomer's elsewhere. What a platform
does differently belongs to its host (`ShakerHostService`, the views in
`ShakerSurfaces`), so the shell itself has as few `#if`s as possible:
the Mac gets what the iPhone has (the engines, Run on the web, the
highlighted editor) because both run the same Apple host
(`apple/host`), and the shell picks the host's views with no `#if`.

This file lists every conditional left in Shaker's own Swift (the
templates in `shared/sample_sources` aside: they are isomer's examples'),
and why it stays. It describes the tree with shaker#57 and the pull
requests that unified the Mac with the iPhone merged (the Mac's engines and
Run on the web, its highlighted editor, its polish pass). When
you add one, add it here; when one can go, take it out of both.

## The shell (shared/app)

Genuine differences between Apple's SwiftUI on the iPhone and on the Mac,
or between Apple's SwiftUI and Isomer's:

| Where | What | Why it stays |
| --- | --- | --- |
| `App.swift`, `ProjectFileSheet.swift` | `canImport(ShakerWorkspace)` | Linux opens an absolute path. Apple platforms use the system file importer and security-scoped access. Both use the same file revision checks. |
| `App.swift`, `MacShelf.swift`, `MacProjectList.swift` | macOS with `ShakerProjectLibrary` | AppKit grants access to selected folders. The project catalog tracks directories and bookmarks. An outline in the system sidebar shows each package’s files. |
| `ProjectFileSheet.swift`, `Actions.swift`, `ShakerApp.swift` | macOS | File has separate New Swift Package and Open commands. The View menu follows the focused editor window. iOS keeps the system file importer. |
| `MacEditorClose.swift`, `ProjectBackup.swift` | macOS, with backup tests on Linux | AppKit processes window close and app termination separately. Both check for unsaved drafts. Shaker backs up local work before opening the new library. |
| `PackageDirectory.swift`, `ProjectLibrary.swift` | Darwin and Linux | Live directory checks hold an open handle. Saved references use inode and birth time, plus the volume UUID on Mac. Linux reads the creation time using statx. |
| `DesktopEntry.swift`, `EditorAgentControls.swift` | macOS and Linux | Desktop builds link the isolated FTLS worker. Settings offers one opt-in loopback MCP connection that follows the active Swift file. The Mac shows the preview beside the source. Linux shows it above the editor. |
| `App.swift`, `ProjectFileSheet.swift`, `SourceLinkSheet.swift` | `canImport(ShakerSourceLinks)` | iOS, macOS and Linux can share a reviewed Swift file. Apple platforms offer the system share sheet and file exporter. Linux supports copying links and saving larger files to a folder. |
| `PlatformAdaptations.swift`, `SourceLinkSheet.swift` | Read-only Swift on Linux uses pages | Measuring thousands of lines in one Text can block input. Page boundaries preserve UTF-8, and the link or file contains all the saved bytes. |
| `App.swift`, the sidebar's toolbar | the Settings gear `#if !os(macOS)` | the Mac has Settings in its Settings scene (⌘,), the place a Mac app's are; elsewhere the gear at the top leading edge, as Visor and Shireworks have it |
| `App.swift`, `projectList` | `.listStyle(.sidebar)` on the Mac, `.insetGrouped` elsewhere | the Mac has no inset grouped style; each is the platform's sidebar |
| `App.swift`, `inlineTitle()` | `navigationBarTitleDisplayMode(.inline)` except on the Mac | the Mac has no navigation bar title modes. The sheets (the editor, the diagnostics, New Project) call this one helper rather than an `#if` each |
| `App.swift`, `plainTextEntry()` | `textInputAutocapitalization(.never)` except on the Mac | the Mac has no autocapitalization to turn off |
| `App.swift`, `runCover` and `fullScreenCoverOrSheet` | the run as a sheet near the window's size on the Mac, with a Stop button (Esc); a full-screen cover elsewhere | the Mac has no full-screen cover, and a Mac can't be shaken (the cover's way out on a phone) |
| `App.swift`, `windowSheetFrame` | a sheet's least size on the Mac | the Mac sizes a sheet to its content, and a run or a web page has no size of its own; elsewhere a sheet fills its column or the screen |
| `App.swift`, `Barred` | a `NavigationStack` around a page off Apple | Apple's SwiftUI gives the detail column its bar (a nested stack strips it on a collapsed phone and squeezes the Mac's sidebar); Isomer's gives a column a bar only inside a stack |
| `App.swift`, `shakerLog` | `NSLog` on Apple platforms, `print` elsewhere | the tests read the unified log on Apple platforms, where `print` is not kept. Isomer's Swift SDKs have `NSLog` from isomer-6.4.2.3, and the Shaker registers isomer-6.4.2.9 (MODULE.bazel), so this can become `NSLog` everywhere: a change of its own, as the tests off Apple read what `print` writes |
| `PlatformAdaptations.swift`, `BuiltInCodeEditor` and `CodeEditor` | the web's `CodeEditor` host view (`codeeditor`, highlighted), a monospaced `TextEditor` everywhere else when no host editor is installed | the Apple hosts install their own editor (`ShakerSurfaces.codeEditor`); the web's is the page's highlighted one. Android's is a `TextEditor` since isomer 0.69, whose Android text fields and editors draw the app's font |
| `PlatformAdaptations.swift`, `BuiltInRunSurface` and `RunSurface` | the web's and Android's host view (`surface`) compiled only off Apple | a `PlatformViewRepresentable`, Isomer's; on Apple the host installs the run surface |

Settings has its own split view. Mac uses a Settings window. Mobile apps
use a sheet. Web and Linux use the full window to keep the controls reachable.

## The Apple host (apple/host)

The iPhone and the Mac share every file; what differs is UIKit against
AppKit, kept to the few lines that touch them:

| Where | What | Why it stays |
| --- | --- | --- |
| `CodeEditor.swift` | `UIViewRepresentable` over a `UITextView`, with the coding-keyboard accessory row, on the iPhone; `NSViewRepresentable` over an `NSTextView` in an `NSScrollView` on the Mac | UIKit's and AppKit's text views; the highlighting, the syntax check, its underlines and the indentation on Return are one coordinator. The accessory row is the iPhone's alone: a Mac has its keyboard |
| `WebViewEngine.swift` | where the web view out of sight lives: in the key `UIWindow` (or a window of its own, for the benchmark of each placement) on the iPhone, in the key `NSWindow` on the Mac | UIKit's windows and AppKit's |
| `ShakeRelay.swift` | each shake posted to all three listeners (Isomer's `.onShake`, the run's device motion, Shireworks' kit's shake to report) on the iPhone; nothing on the Mac | each of the three overrides UIWindow's `motionEnded`, and only one override is in place, so the others' notifications are posted from it. A Mac has nothing to shake. It can go once isomer and the kit share one override |
| `ShakerApp.swift` | the Mac's window: its default and least sizes; its Settings scene (⌘,); View › Search Projects (⌥⌘F) | an iPhone or iPad window has no size to set, and Settings is a sheet there. Search Projects finds the sidebar's AppKit field (NavigationUI's ListSearchChrome keeps its focus to itself); an iPad's search is the system's `.searchable` |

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

## Orbit

On macOS, `OrbitApp.swift` mounts a first responder behind the game surface.
`Pilot/OrbitDevices.swift` routes keyboard and controller input while the game
has focus. The browser build uses Isomer Metal. Linux can run the same
simulation headlessly and verify a saved take. See [Orbit](orbit.md).

## Slalom

The example uses the same SwiftUI scene and game code on Apple, Linux
and the web. In SlalomTests.swift, `SWIFT_PACKAGE` imports the testable
Slalom executable under SwiftPM. The optimized Bazel test compiles the
game sources into its test module so the shipped library can stay optimized.
