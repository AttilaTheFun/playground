# Swift packages in the browser

Open [Shaker](https://attilathefun.github.io/shaker/app/) to edit a private browser copy of Examples. On a fresh install, Shaker unpacks the same `Examples.zip` that ships with the Apple apps. It leaves existing projects and edits alone.

## Try a change

1. Open **Examples**. In **Choose Product**, select **2048**.
2. Choose **Run Product**. The first run downloads the Swift compiler and SDK. The game opens in a separate view with a **Stop** button and an inspector.
3. Stop the game. Use **Open Quickly** to open `Sources/Game2048/Game2048.swift`. Replace `"SCORE"` with `"POINTS"`.
4. Choose **Run Product** again. The score header now reads **POINTS**. The editor automatically saves changes in this browser.

## Inspect a model

In **Examples → Content**, choose **Falling Vase** under **Editors**. The 3D Studio modal reads static Swift declarations without running the scene. **Open With → Show Declaration** opens the shared `#Editor` declarations in `Sources/SceneEditors/Scenes.swift`. Choose the numbered button for Falling Vase to return to Studio. Drag the shaded viewport to orbit the camera. Choose **Move G** and drag to move the vase along the selected axis. **Undo** restores the original position. Change the height with the slider and choose **Open With → Swift Source** to inspect the updated literal. Switch to **Files** to browse the package, or use a numbered control beside the source to reopen an editor.

**Pocket Watch** and **Living Room** include read-only parts captured from a saved pose. Use **Hide context** or **Show context** to compare the editable objects with the complete assembly. Editing a supported literal retains the saved context. Changes elsewhere in that module can make the capture stale. Studio then shows the editable objects alone. [Generate a new capture](../../tools/studio_context/README.md) in the trusted project to update the surrounding parts. ZIP downloads keep the original capture bytes unchanged.

Content lists editors across the package. Under **Products**, choose a product to select it and open its main source. In **Files**, up and down move focus between visible rows. Left and right collapse and expand folders, the manifest and its declared dependencies. Return opens a focused file. Expand **Package.swift** to see each dependency’s requirement and referenced products.

A project can register editors and set the initial navigator using a literal `Editor.swift`. If the configuration omits `.source`, the workspace opens a gallery of visual documents. **Configure Editors** opens `Editor.swift` so you can change the registration. File names remain visible in **Files**. For `#Editor` sites with `@Editable` fields, choose **Instance** for one call or **Defaults** for the model declaration. **Reset** removes an instance override. Browser editing uses the built-in inspectors and runs no project-supplied editor code.

## Edit image and audio recipes

To create a document, open a Swift ZIP containing a target that declares both `ShakerEditor` and `ShakerMedia`. Choose **New Media** and a target. Start with an image gradient, a tone, or an existing BMP or WAV packaged by that target. Enter a document name and choose **Create**. Shaker adds a Swift file to the selected folder in its app-private copy. It leaves the manifest and existing files unchanged.

For [recipes with relative resource paths](../../docs/media-recipes.md), the lock beside a path identifies a read-only input. Shaker checks the original and the recipe together before saving an edit.

A file containing one literal `#Editor("Image")` or `#Editor("Audio")` recipe opens under **Content** by filename. Choose **Open With → Swift Source** to see the recipe. The browser reads and validates the entire declaration before editing it.

- Import an uncompressed 24-bit BMP or a [supported PCM or float WAV](../../docs/media-recipes.md), or edit the existing gradient or tone. The browser reads the selected file once. It has no permission to change the original.
- Choose **Analyze WAV…** to compare a sound with an editable synth without importing the file. **Analyze Current Input** works on the loaded sample or tone. A local Web Worker runs the Swift analysis. The browser fetches the Wasm processor on first use. The WAV stays on the device.
- **Use Synth** keeps the effects and replaces the input in one edit. **Export Swift…** downloads a named function for a target that imports `ShakerMedia`.
- **Crop…** opens a visual selection. Drag a corner or enter pixel coordinates, then choose **Apply Crop** to commit one edit.
- **Add Effect** appends a change. Move effects up or down to change their order. **Download BMP** and **Download WAV** export the result.
- **Freeze** stores the rendered output alongside the original input and effects. **Unfreeze** re-enables editing. **Flatten…** requires confirmation because it replaces the recipe’s input and effects with the rendered result.
- If the target declares `Sources/<module>/Resources`, `Resources/<module>` or `Resources` as a resource directory, imports and renders each get their own file there, up to 4 MiB. Otherwise the recipe embeds the bytes and imports are limited to 64 KiB.
- **Undo** reverses the latest inspector edit. **Download Swift ZIP** includes originals, published renders and resource files retained after undo. Reopen the ZIP to keep editing on another device.

## Move or recover work

- **Project Options → Open…** copies Swift sources from a folder. Generated folders, binary resources and other files stay on disk. The browser has no permission to change the original folder.
- **Download Swift ZIP** saves the package files in the browser copy. **Project Options → Open Swift ZIP…** imports a separate copy. This accepts Shaker's stored ZIP format with a root `Package.swift`. Swift files, `Package.resolved` and `README.md` are editable. Other entries appear as read-only resources in **Files**. Downloads include their original bytes. Hidden files and generated folders cause the entire ZIP import to stop so you can choose a different archive.
- Browser copies can contain up to 2,048 files and 16 MiB of file data. Clearing site data deletes them. Download work you want to keep before clearing storage or switching devices.
- If two tabs change the same file, the stale tab pauses autosave and keeps its draft available. Use **Save a Copy** before **Reload Saved File**.
- **Delete Browser Copy** removes Examples until you choose **Project Options → Open Examples**. Opening Examples again while it exists returns to your edits.

## Run a command

Choose an executable in **Choose Product** and select **Run Product**. A command can use top-level code in `main.swift` with additional Swift files, or a type with `@main` and a synchronous `static func main()`. A single source file with top-level code can have any name. SwiftUI apps and commands can be different products of the same package.

The terminal streams standard output and identifies standard error with **stderr ›**. When the program calls `readLine()`, type a line and press Return or **Send**. Choose **EOF** to end standard input. **Stop** terminates the worker, including a command waiting for input or stuck in a loop. **Done** closes the exit status and transcript.

Live input uses WebAssembly JavaScript Promise Integration. If the browser lacks it, the terminal offers **Input before launch**. Enter the lines your command needs and select **Start Command**. Shaker sends EOF after these lines. Use a browser with live input support for prompts that depend on previous answers.

The browser compiler builds the command locally. A dedicated worker runs the result with an empty environment and no network imports. Only the target graph’s declared bundle resources are mounted, read-only. The command has no access to the editor’s project directory. Commands have up to 256 MiB of WebAssembly memory. Each input submission accepts 64 KiB. The terminal keeps recent text and stops a program after 1 MiB or 16,384 output writes. The optional FTLS compiler does not build commands.

## Share a library between products

Open a Swift ZIP created from **App, Library and Command Line Tool** in Shaker. This template contains a library, a SwiftUI app and a command. In **Choose Product**, select **MyApp** and choose **Run Product**. The greeting comes from `Resources/ProjectLibrary/Message.txt` through `Bundle.module`. Change the return value in `Sources/ProjectLibrary/Greeting.swift` to `return message + " from Swift"`. Select **MyCLI** and run it. Type your name in the terminal to see the same greeting. Open `Sources/MyApp/App.swift` and choose **Preview** to see the change without switching products.

## Build limits

Shaker reads literal product and target declarations from `Package.swift` without executing the manifest or fetching dependencies. **Run Product** supports a SwiftUI app with an `@main` entry point or a command-line executable. Each build has one product target and can include regular Swift library targets from the same package. Shaker compiles each one as its own module in dependency order. The build covers up to eight targets, 256 Swift files, 4 MiB of source and 32 MiB of intermediate module outputs. Tests and unrelated targets stay out of the build.

Use **Open Swift ZIP…** to include resources. `.copy` keeps the copied file or directory name. `.process` supports ordinary files copied by filename, with no platform-specific conversion. The browser accepts up to 128 resource files totaling 2 MiB per build. SwiftUI apps read private temporary copies and commands read from memory. A library download includes the resource bytes in its object file. The originals in the project stay unchanged.

For a literal dependency on `https://github.com/AttilaTheFun/shaker.git` pinned with `exact: "0.74.1"`, the browser uses Shaker’s embedded preview SDK. It includes ShakerGeometry, ShakerMaterials, ShakerScene, ShakerRendering, ShakerAnimation, Physics, Destruction, Furniture and ShakerWorld simulation APIs. The SDK can differ from the published release. SwiftPM uses the package’s declared release. If the SDK lacks the Metal viewport, open the package in Xcode on a Mac to run those scenes.

On desktop browsers, controls in the source gutter follow their declarations as you scroll. Phones use a separate scrollable list with larger numbered buttons. Choose the numbered eye beside a file-level `#Preview` declaration to open that preview alongside its Swift source. **Preview** in the toolbar also lets you choose a named preview. The preview uses companion files and local dependencies from the source’s own target when it has one unambiguous owner. Other previews compile as a single file. Your **Run Product** selection stays unchanged.

To build a library, select its product and choose **Build**. **Download Library** saves a compiled `.swiftmodule` and relocatable WebAssembly `.o` for the library and each local dependency in a ZIP. These files target `wasm32-unknown-wasip1` and require a matching Swift toolchain. Building a library launches no guest. Editing or changing products clears the download. This workflow supports regular targets named with a simple ASCII Swift identifier. Outputs over 8 MiB require SwiftPM.

For targets requiring other packages, specialized resource processing or unavailable frameworks, use **Download Swift ZIP**, unpack it, review the source and open `Package.swift` in Xcode. You can also run a trusted package with `swift run <product>` on a supported host. If you imported only the Swift files of a larger project, copy your changes back into the complete original project first so the resources are present.

Map Explorer uses the browser's DOM renderer for interactive maps. Isomer's current WebGPU guest renderer cannot draw this map. Shaker selects DOM for builds that import `MapKit` or `IsomerMapKit` and retains the renderer setting for other projects. OpenStreetMap provides the tiles, which require a network connection.

If your browser lacks sufficient memory or cannot load the compiler, you can still download the package. A failed build leaves your files available for editing.

## Browser checks

After building `//web/shaker_web_application`, set `CHROMIUM` to your Chromium executable and make `playwright-core` available to Node. Run from the repository root and use absolute paths for the built site and toolchain. These checks intercept all network requests locally.

```sh
work=$(mktemp -d)
swiftc -swift-version 6 Sources/ShakerMedia/*.swift \
  Sources/ShakerWorkspace/ProjectExport.swift \
  Sources/ShakerWorkspace/ProjectExportPrivacy.swift \
  web/shaker_web_application/fixtures/Media.swift -o "$work/create-media"
"$work/create-media" > "$work/Media.zip"
bazel run //web/shaker_web_application:toolkit_fixture > "$work/Toolkit.zip"
cd web/shaker_web_application
node browser_inspector_test.cjs "$SITE" "$work/Media.zip"
node browser_folder_test.cjs "$SITE"
node browser_folder_run_test.cjs "$SITE" "$TOOLCHAIN"
node browser_product_test.cjs "$SITE" "$TOOLCHAIN"
node browser_terminal_test.cjs "$SITE" "$TOOLCHAIN"
node browser_modules_test.cjs "$SITE" "$TOOLCHAIN" "$work/Toolkit.zip"
node browser_map_test.cjs "$SITE" "$TOOLCHAIN"
SHAKER_WEBGPU=1 node browser_map_test.cjs "$SITE" "$TOOLCHAIN"
```

The last check requires WebGPU. It verifies that the inspector reports DOM for a map and that a subsequent game launches on WebGPU.
