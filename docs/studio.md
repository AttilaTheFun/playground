# Standalone Studio development app

For the editor in Shaker, see [3D Studio in a Swift package](studio-source.md). This page describes the separate Studio development target and its scene files.

## Run locally

```sh
bazel build -c opt //studio:web_site
python3 -m http.server 8200 --bind 127.0.0.1 --directory "$(bazel info bazel-bin)/studio/web_site"
```

Open [localhost](http://127.0.0.1:8200/). Stop the server with Control-C. On a Mac with Xcode, use `bazel run -c opt //studio:macos` to run the native Metal app. Both share SwiftUI views. The browser uses Isomer and WebGPU. Without a GPU adapter, or with `?viewport=cpu`, a lower-resolution CPU ray tracer fills the same viewport. The two renderers approximate lighting differently. Software playback trades resolution and speed for portability.

## Break and restore the vase

1. Drag in Orbit or Pan. Click an object or a hierarchy row to select it. Focus frames the selection. Reset restores the camera.
2. Pick Move, Rotate or Scale and drag a colored axis. A single undo rolls back that drag. Use the inspector to change the profile or finish.
3. Press Play to apply an impulse to the vase, then scrub over the impact. Start restores the authored scene. Try increasing the mass, raising the breaking energy or removing the destruction component. See [physics limits](dynamics.md).
4. Save writes a local version with the last built profile and its samples. Unbuilt Swift drafts are stored separately in that same version. A dot beside the title marks unsaved changes. Opening a different scene saves edits first and starts fresh undo history. If saving fails, the current scene stays open. The native app also attempts to save edits under Application Support/Shaker Studio when the window closes. Browsers can prompt before leaving a modified scene but may skip the prompt, especially on mobile. Save explicitly and export important work to a file. Browser storage belongs to this site and can be cleared.

The browser puts the viewport first. At narrow widths, tap **Inspector** to open the controls below the scene or beside it in landscape. **Scene** contains Open, Save, Library and Export. Wide windows can show the hierarchy and inspector together.

## Share a touch-friendly website

Choose **Export** and select Fit, 9∶16 or 16∶9. Choose whether a tap plays or pauses, focuses a mesh or resets the view. Tap sound adds a synthesized click. The recipient can rotate the view, adjust lighting and scrub animated scenes. This is a player for one scene. It does not compile Swift.

Choose **Export site** in the web app or **Export Interactive Website** in the Apple app. Save the ZIP, review its contents, then serve the unpacked folder over HTTP with Wasm support. No scene data is uploaded by Shaker. The ZIP includes scene names, hidden geometry, lighting and animation, so review them before publishing. Keep a separate editable .shaker document. The web app reads the player from the same site. Apple apps include a matching player for offline export. Both include Shaker’s license and Isomer’s third-party notices.

To work in a file-capable chat, use the [agent kit](agent-kit.md). For a local build, build the combined site or place `//studio:viewer`'s player.zip beside a **copy** of the standalone Studio index.html. For headless export, build `//:shaker` and `//studio:viewer`, then run

```sh
bin="$(bazel info bazel-bin)"
"$bin/shaker" create watch -o Watch.shaker
"$bin/shaker" website Watch.shaker --player "$bin/studio/viewer/player.zip" --frame portrait --tap play -o Watch.zip
```


## Play Snowshift

The standalone Studio build contains the [game sources](../studio/Snowshift). To test device recovery and the in-game source viewer with Playwright Core, set `CHROMIUM` to the browser executable and run `node tests/e2e/snowshift.cjs "$(bazel info bazel-bin)/studio/web_site"` after building the site.

Choose **Open Scene → Snowshift** on Mac, iPhone or iPad, or **Open → Play Snowshift** in a WebGPU browser. Studio saves pending edits as a local version first. Choose **Drop in** to ride the 1.62 km Afterglow course with Astra.

Steer with your left thumb, push up to boost and pull down to brake. Tap **Jump** with your other thumb and slide to **Spin**, **Grab** or **Backflip**. Land upright to bank the points. Aim for 15,000 points for gold.

On a keyboard, use A and D to carve, W and S to boost and brake, Space to jump and J, K or L for tricks. P pauses and R restarts.

Choose **Pause → Swift** to read the game’s Swift files, including `Moves/Backflip.swift`. The built-in demo uses compiled moves. Return to Snowshift and choose **Resume** to continue, or **Done** to return to the same Studio scene. Leaving the demo ends the run.

## Browse Swift files

Use **Scene Actions → Swift Source** on Apple devices, or **Swift** on the web. Choose **Files** to browse and filter the Swift files by their project-relative paths. The list includes drafts and marks each unsaved file. Returning to its saved text clears the mark. A scene without Swift says so. Try **Living room** and open `Sources/ShakerExamples/LivingRoom.swift`, then look for `Sources/Furniture/Chair.swift`. These previews show the original example code. Inspector changes live in the scene document.

Choose **Edit Draft** on a reference file to try changes in Shaker’s code editor. **Preview** shows your draft with Isomer Storybook’s Swift highlighting. Use **Show Source** and **Show Draft** to compare it with the original. Switch files freely. **Save** keeps the drafts in your local project. Reference edits leave the rendered scene unchanged. Files with a supported live compiler keep their own Build button.

Browsing a file does not build it. Reference files and drafts travel with a project export, so review them before sharing. A website presentation omits both.

## Profile function

You can edit and save a draft of `Radius.swift` on any device. Building it requires an optional host compiler supplied separately. The standard build can edit parameters and simulate without a compiler. A saved custom profile opens with its sampled radii and read-only shape controls when a compiler is unavailable.

A development host can serve a compatible worker compiler under `compiler/` and opt in with `?compiler=swift`. Only use a trusted compiler that enforces the entry signature and meters function and loop execution. The module takes four Float arguments in the order shown, returns one Float and imports nothing.

```swift
public func radiusV1(_ t: Float, _ base: Float, _ neck: Float, _ bulge: Float) -> Float {
    base + (neck - base) * t + bulge * 4 * t * (1 - t)
}
```

Change 4 to 8 and choose Build. The default scene's midpoint radius grows from 0.1295 m to 0.1945 m. A subsequent syntax error leaves that shape and the inspector operational. Save to keep the unbuilt draft alongside the working scene. See [documents and generation handling](documents.md).

## Material and system modifiers

With a compatible compiler, choose Swift, then Files and Finish.swift. Try this on the falling vase.

```swift
import ShakerScene
import Physics
import Destruction

public func finish(_ node: Node) -> Node {
    node.steel().rusty(amount: 0.48).wet(amount: 0.33)
        .physical(mass: 0.65)
        .destructible(energy: 0.61, pieces: 9)
}
```

Build, press Play, then Start. Remove the last call, build again and play. The vase falls intact. Undo restores both the earlier source and fracture behavior. A build always starts with the vase's current geometry and transform, the original lagoon glaze and no rigid body or brittle component. This makes repeated builds predictable. The inspector can adjust the resulting values until the next build.

The first compiler interface accepts a chain of calls on the node with literal arguments. Use oak or steel to choose a material, then varnished, scratched, dusty, dirty, rusty or wet with an optional amount from zero to one. Physical adds mass, bounce and friction. Destructible takes energy in joules and three to 32 slices per band. The host checks the version, selector, arguments, numeric ranges and document revision before installing the whole edit. The compiler cannot change selection, allocate Metal resources or modify the scene directly.

### Drive modifiers from the inspector

With the original Finish.swift showing, choose Inputs to load and build a second example. It requires version 2 of the compiler interface.

```swift
import ShakerScene
import Physics
import Destruction

public func finish(_ node: Node, weight: Float, weathering: Float) -> Node {
    node.steel().rusty(amount: weathering)
        .physical(mass: weight)
        .destructible(energy: 0.61, pieces: 9)
}
```

The Swift inputs section exposes Weight and Weathering. The host passes a snapshot in that order to the compiled function on each change. Raising Weight changes how far the same impulse moves the vase. Weathering drives the amount of rust. Both values, the resulting appearance and the system components travel together through undo and project files. After a failed build the controls continue to use the last good source. Reopening a saved file restores its appearance. Build Finish.swift to enable its inputs again.

## Moving between tools

Use Open → Watch for [Meridian](meridian.md), an animated skeleton pocket watch. Choose Animated GLB to include the full clip.

Use Open → Living room for the furnished interior. The 16∶9 button shows the camera framing used for the exported still. Choose Trace for soft shadows and Metal for interactive directional shadows. Scroll to Environment in the inspector to add [softboxes or an HDR panorama](rendering.md#environment-lighting). The software preview prioritizes speed and may show aliasing.

Save keeps a version locally. Export → Project gives you a portable .shaker document for the [command line](automation.md). Export → GLB captures the visible pose, including simulated fragments, and PNG renders a 960 × 540 still. Use Open → Import to read a .shaker file from disk. It opens only after decoding and validating the scene. Source text in an imported document stays inert until you explicitly choose Build.

## Record a shot

In a desktop window, open the vase and scroll down the inspector. **Create clip** starts a four-second take. Keyframed playback takes priority over physics while the clip exists. Undo the clip creation to restore the simulation.

1. Leave **Auto key** on. Drag the playhead to two seconds, choose Move and drag the red X handle. A pair of diamonds marks the original pose and the new key. Scrub between them.
2. Orbit the view and choose **Key camera**. A later first key also captures the original scene camera at zero. **Follow camera** resumes the track after manual navigation.
3. Switch between Camera and Object beside the arrow buttons. Use the arrows to seek exactly to the previous or next key. **Delete key** removes the current time from the camera or from all tracks on the selected object. Undo restores the whole operation.
4. Save the take. Export Project keeps every track and the embedded Swift source. Animated GLB supports transforms and fixed-FOV camera motion. Use a PNG sequence for animated materials, lights and procedural shape changes.

Auto key records gizmo movement, material and light sliders, and vase geometry when a live profile is not overriding it. System parameters and live Swift controls still change the base scene. Rotations use a single local axis per object, expressed as an unwrapped angle. Choose the same axis on later keys. Position and scale use independent channels. The timeline snaps to nearby keys and otherwise scrubs at 30 frames per second. Key controls appear when the center panel is at least 475 points wide.

## Switch between Swift projects and Studio

On iPhone, open **3D Studio** from the same list as your Swift projects. On iPad and Mac the scene opens beside the project sidebar by default. Select a Swift project to return to its code, agent conversation and Run controls. The native workspace remembers which kind of project was last active on a wide screen. It keeps the scene, undo stack and camera in memory while the window stays open. The experimental Metal-rendered app shell remains a Swift project host. Use the default SwiftUI shell for the native scene workspace.

- Tap a mesh to select it. Drag with one finger to orbit, two to pan, or pinch to zoom. Choose Move, Rotate or Scale and drag the handles to change a transform.
- Open the inspector with the sidebar button. Choose **Objects** to find a mesh, **Details** for geometry and physics, or **Material** to change its finish. Drag the phone sheet upward to see more controls. In phone landscape the inspector sits beside the viewport.
- Use the ellipsis menu for **Open Scene**, **Save Version**, **Import** and **Export**. The iOS Files picker accepts scene documents and HDR lighting maps up to 64 MiB. The phone edits geometry directly and previews scene source. Compiling a scene program requires Mac or a browser with the scene SDK. Ordinary Swift projects retain their own compiler.
- On Mac, **File** opens a scene (⌘O), saves a version (⌘S) or exports (⇧⌘E). Use **Edit** for Undo and Redo. The inspector shortcut is ⌥⌘I.

Build the app for your platform.

```sh
bazel build -c opt //web/splash_web_application:site
bazel build -c opt //apple/shaker_macos_application
bazel build -c opt --ios_multi_cpus=sim_arm64 //apple/shaker_ios_application:shaker_ios_sim_application
```

Add `--define=shaker_studio=0` to an app build to exclude the Studio workspace. The Mac opt-out also omits the scene SDK and worker. Test a packaged editor with `node tests/e2e/standard_editor.cjs /path/to/site`, adding `--without-studio` for that build.

Serve the web site as described in [the web guide](shaker_web.md). The site target alone has no in-browser toolchain. The packaged Swift compiler and the optional Studio worker compiler are separate. In a desktop browser, choose **3D Studio** in the sidebar. **‹ Projects** saves changed scenes before returning to the Swift editor. A failed save keeps the scene open. Reopening Studio in the same window keeps the playhead, Swift buffers and undo history. A browser refresh ends that session. Open saved versions from Studio's Open menu.

Run `node tests/e2e/studio.cjs <combined-site-directory>` with Playwright Core and Chromium to check the transition with a camera key and undo. The test uses a fresh context, intercepts all requests and runs without a model account or GPU.

A web host advertising the `local-preview` capability replaces the chat pane with a source preview and hides account settings. Hosts serving sample projects on a shared origin should also isolate the project's storage namespace, omit account migration and disable external requests.

### Build a whole scene from Swift

The browser can run a Swift function that returns a Scene when the host includes the scene SDK. This extra setup is independent of the sidebar and the small FTL Swift profile editor. Package the normal local Swift compiler as described in the web guide. Stage the additional modules from the matching Bazel build alongside its compiler.

```sh
bazel build -c opt //studio:scene_sdk
python3 tools/shaker/stage_scene_sdk.py "$(bazel info -c opt bazel-bin)/studio/scene_sdk" /path/to/site/app/toolchain
```

Open `app/?scenes=swift`, choose **3D Studio → Open → Swift scene** and edit the function below. Select **Build scene** to run it. The floor and lighting are ordinary editable nodes in the initial example.

```swift
import Furniture
import ShakerScene

func makeScene() -> Scene {
    Scene("Reading room", camera: Camera(eye: [1.4, 1.2, 3.1], target: [0, 0.68, 0])) {
        Chair(upholstery: .spruce).positioned([-0.4, 0, 0])
        FloorLamp().positioned([0.42, 0, -0.24])
        Node("floor", geometry: .box(size: [12, 0.1, 12])).oak().positioned([0, -0.05, 0])
        Node("key", light: Light(.sun, intensity: 2.3)).rotated(0.7, around: [1, 0, 1])
    }
}
```

Try replacing `FloorLamp()` with `CoffeeTable().scaled(0.72)`. For a complete furnished scene, use the following file.

```swift
import ShakerExamples
import ShakerScene

func makeScene() -> Scene { LivingRoom.scene() }
```

### Generate inspector controls from Swift

In a fresh **Swift scene**, choose **Inputs → Build scene**. Drag Vessels to change the number of pots or Weight to change every rigid body. One drag produces one undo step. The example uses the following pattern.

```swift
import ShakerScene
import Physics
import Destruction

func makeScene(_ inputs: SceneInputs) -> Scene {
    @SceneInput("weight", "Weight", 0.1...3, unit: "kg", in: inputs) var weight: Float = 0.65
    return Scene("Stoneware") {
        Vase().identified("pot").physical(mass: weight).destructible(health: 60)
    }
}
```

Use a stable unique ID per control. The generated scene carries each field’s ID, label, limits, step, unit and current value. Inspect these with `shaker inspect Stoneware.shaker`. Editing the function preserves compatible input values by ID. A change to the default or unit, or a value outside the new range or step, restores the Swift default. A slider change runs the compiled function in a fresh worker with the new values. The browser keeps up to two compiled modules in memory for undo. A syntax error leaves the last working inputs usable. Opening a saved project requires an explicit build before sliders can run its source again.

The browser compiler runs locally on demand. **Build scene** and input changes match objects by stable paths such as `shelf/pot`. Visual edits survive when the corresponding Swift value stays the same. For example, changing the spacing in X keeps an object’s hand-edited Z position. Swift wins a conflict on the same axis. Rotation, material and light are each compared as a unit. When the source and inputs match exactly, a rebuilt transform may differ by up to four floating-point steps per component without displacing an inspector edit. This accounts for small differences between native and browser math. Vases and system components are compared field by field.

New Swift objects appear in source order followed by visual additions. Deleting an object visually keeps it out of subsequent builds while its ID remains in Swift. Removing or renaming a generated ID in Swift drops its old subtree, including any added children. A generated ID colliding with a manual addition, invalid geometry or a missing animation target aborts the build. Use **Reset to Swift** to rebuild with initial inputs and discard visual changes in one undoable step. Animation tracks are retained and must still be valid. Files from before this feature have no generated baseline. Their first successful build replaces the scene.

The editor checks the merged result before publishing. A compiler diagnostic, trap, invalid mesh, cancellation or stale result leaves the previous scene intact. A saved document carries its resolved nodes, the last successfully built source and any unbuilt draft separately. Opening it executes no source.

Each explicit browser build gets a dedicated worker. The browser compiler has two minutes and the scene reactor has five seconds including instantiation. The reactor links the scene libraries, with no application services or open directories. Its linear memory is capped at 256 MiB. The returned document is limited to 8 MiB and the source to 131,072 UTF-16 code units. Compiler memory and browser overhead are additional. Use source you trust.

Run `node tests/e2e/studio.cjs /path/to/site --scenes` with Playwright and Chromium available to test the integrated build, editing, undo, failure and cancellation.

### Compile Swift scenes on a Mac

The combined macOS build above bundles the scene SDK automatically. Open **3D Studio → Open → Swift scene**, choose **Inputs**, then **Build scene**. Move **Height** to update the geometry without compiling again. Try a syntax error, then undo the last inspector adjustment. The standalone Studio app can open the saved scene without a compiler.

A Mac build uses the bundled Swift frontend and linker on the app’s compiler queue. Cancel, closing the scene, returning to Projects or a two-minute deadline stops the active compiler or linker. The driver gives the tools a private working directory, home and temporary directory, with the scene source, bundled harness and SDK as inputs. The tools run with the host’s permissions. This is not a compiler sandbox. Only compile trusted source. Each window has its own temporary WebKit page that runs scene Wasm in disposable workers with the same five-second evaluation limit as the browser. The last two successful modules remain available for input edits until the scene closes.

For a portable check of the compiler and worker, run the following from the repository root with Swift, Playwright Core and Chromium installed. Use a matching desktop toolchain directory from the app’s resources or Linux package. This checks compilation, diagnostics, input edits, cancellation of both tools, deadline handling, cleanup and recovery. Check WebKit and Metal separately in the actual Mac app.

```sh
bazel build -c opt //studio:scene_sdk
node tests/e2e/desktop_scene.cjs /path/to/shaker_toolchain "$(bazel info -c opt bazel-bin)/studio/scene_sdk"
```

### Render a still

**Export → PNG** uses the fast 960 × 540 preview. **Export → Path trace** lets you set image height, samples per pixel and bounce count for a 16:9 image. Start with 270 lines and four samples. Raise the samples to reduce grain and the bounces for more indirect light. Light comes from lamps, luminous surfaces and the sky. The renderer uses the CPU, including in the browser.

The render uses the camera and visible pose at the moment you choose **Render PNG**. The export button shows the completed percentage. Press it to cancel before the download or save dialog. Opening a different document also cancels an unfinished export. See [rendering](rendering.md) for headless commands and limitations.

### Paint and layer finishes

Select a mesh and choose **Paint** at the top of the inspector. Try **Steel → + Rust → + Wet → + Dirt**. Finishes run from top to bottom. Move dirt above wetness to wet the grime, or below it to cover the wet surface. Arrows change the order, and each amount is independently editable. Changing the base material keeps these layers. Choose **Object** to return to the normal controls.

Animation tracks follow their layer when you move it. Remove the keys on an animated layer before deleting it. A Swift finish function can overwrite hand-edited materials the next time it runs. Emission lights nearby objects when using **Export → Path trace**.

The equivalent document edits for an initially uncoated vase are

```json
[
  {"finish":{"path":"vase","change":{"append":{"_0":{"finish":"rust","amount":0.55}}}}},
  {"finish":{"path":"vase","change":{"append":{"_0":{"finish":"wet","amount":1}}}}},
  {"finish":{"path":"vase","change":{"append":{"_0":{"finish":"dirt","amount":0.5}}}}},
  {"finish":{"path":"vase","change":{"move":{"from":2,"to":1}}}}
]
```


### Eclipse

Paste [Eclipse.swift](scenes/Eclipse.swift) into a new Swift scene. It builds a celadon bottle, a turned jar and a shallow bowl. Change the bottle height and watch the brass bands follow its profile. Slide the luminous disc behind the pieces, then choose **Export → Path trace** to see its light on the table. All three pieces are decorative. Their nodes have no physics components.

## Add a model

Open **Import** and choose a .glb or .stl file. Shaker inserts the model at the camera target. Undo removes the whole import. A .shaker file instead opens a project. The CLI also accepts `shaker import-model Model.glb -o Model.shaker`.

Use static uncompressed triangles. GLB reads translation, rotation, scale, normals, UVs and basic material factors. Textures, embedded animations, cameras and lights are skipped. Bake skinning and node matrices before import. Binary and ASCII STL coordinates are interpreted in millimetres. Shaker skips and counts zero-area faces. A file containing only those faces or any non-finite coordinates is rejected. Stay within 250,000 triangles and 64 MiB for both the input and the completed project.

## Export a video

Open an animated scene in the Apple app, choose **Export**, set **Framing** and choose **Export MP4**. Use 9∶16 for 540 × 960 pixels. Fit and 16∶9 export at 960 × 540. Shaker renders the whole clip at 30 frames per second with a separate playhead, including the camera track if enabled. The H.264 movie is silent. Clips can be up to 60 seconds. Tap sound belongs to the interactive website. Video export requires an available H.264 encoder.

## Find animated objects and save work

A filled diamond marks an animated object in the hierarchy. An outline in
the animation column marks a group with animated descendants. The scene
count includes all objects and the camera. Multiple changes on one object
at one time share a marker. Choose **Find keys** on the web timeline or
**Find Keys** in the Apple keyframe menu to reveal a keyed object when
the current selection has no keys. On a narrow web screen tap the scene
key count.

Undoing back to the saved document clears the unsaved indicator, unless a
source draft still differs. Exports use the scene name with the selected
extension. Characters that cannot be used in a filename become spaces.
