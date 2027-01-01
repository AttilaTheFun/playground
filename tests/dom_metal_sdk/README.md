# Full SwiftUI web SDK check

This opt-in test uses the full web host for a SwiftUI app with a DOM button and a Metal surface. The existing hot preview SDK and shipping hosts are independent of these targets.

## Prepare once

From the repository root on a desktop builder, prepare the SDK, runtime and bundled toolchain. The test driver needs Swift 6.4. The browser check needs Node, Playwright Core and a Chromium build with WebGPU and SwiftShader.

~~~sh
bazel build -c opt //tests/dom_metal_sdk:sdk //tests/dom_metal_sdk:runtime //shared/compiler:toolchain
bazel test -c opt //tests/dom_metal_sdk:runtime_test
work=$(mktemp -d)
site=bazel-bin/tests/dom_metal_sdk
swiftc -swift-version 6 -module-cache-path "$work/cache" \
  shared/compiler/BundledCompiler.swift shared/compiler/CompilerArguments.swift \
  shared/compiler/SceneProcess.swift tests/dom_metal_sdk/main.swift -o "$work/compile"
~~~

The SDK includes one full Isomer module and the matching web SwiftUI host. Its manifest supplies the archives and host exports. The SDK transition sets ISOMER_NO_SWIFTUI_MACROS only on IsomerSwiftUICore so ordinary @State uses the property wrapper available to a bundled compiler. The transition references the generated target from the pinned SwiftPM rules. Recheck that label when changing Isomer, Bazel or the SwiftPM extension.

## Compile and run

The next two commands consume only prepared files. Choose an unused output path for each compilation. Set CHROMIUM to the browser executable if it lives outside Playwright's cache.

~~~sh
"$work/compile" bazel-bin/shared/compiler/toolchain/shaker_toolchain "$site/sdk" \
  tests/dom_metal_sdk/Fixture.swift "$work/app.wasm"
node tests/dom_metal_sdk/check.cjs "$site/runtime" "$work/app.wasm" "$work"
~~~

Playwright fulfills requests from the runtime and Wasm file locally. The page imports runtime/boot.js with the generated app_bridge.js and swift_ffi_runtime.js beside it at the site root. The bridge invokes swift_ffi_isoStart, which installs the app. The DOM host asks for frames through swift_ffi_isoMetalViewFrame and uses isomer_metal_webgpu.js to present on the view's canvas.

The test checks the linked exports and samples the visible canvas before and after **Change color**. It hides and restores the drawing surface twice, checks that the chosen color persisted, then changes it again. It saves Lagoon.png, Coral.png, Remounted-1.png, Remounted-2.png and After-remount.png. Use trusted fixtures only. A product integration needs its own isolated browser context and access policy for project code.

## Trial in the browser editor

The trial uses a private copy of a built editor and the normal browser toolchain from `tools/browser_toolchain/stage_bundle.sh`. Set `editor` to the directory with the editor's index.html and `toolchain` to the directory containing manifest.json and the browser compiler. Use the same Swift version as the full SDK. With `work` and `site` from the earlier commands, run these commands using Node 22 and Chromium with WebGPU. The test removes `Element.moveBefore` so mounting cannot depend on that browser API.

~~~sh
node tests/dom_metal_sdk/trial/stage.cjs "$editor" "$toolchain" "$site/sdk" "$site/runtime" "$work/trial"
node tests/dom_metal_sdk/trial/check.cjs "$work/trial" "$work"
for example in LivingRoom PocketWatch FallingVase
do
  node tests/dom_metal_sdk/trial/check.cjs "$work/trial" "$work" "$example"
done
~~~

The stage command copies the site into a new directory and adds the optional compiler, renderer and standalone bridge. It checks that the editor and SDK runtime modules agree, including their imports. The trial reuses the editor’s stamped runtime URLs. The normal site omits the additional files.

The browser test serves all requests from local files. It opens a multi-product folder, runs an ordinary app, then runs an app that reaches Metal through a library. It selects the ordinary product again and opens a preview in the other app. Both Metal runs must visibly change color, close their frames and keep the editor selection. After a broken edit, the preview keeps its selected color and displays the failure inline. The test refreshes a corrected declaration, opens and closes the file picker, and checks that Stop prevents a later sheet from restarting the preview.

The final loop checks the editable Examples package from the staged editor. Each product and its preview must draw visibly different frames after changing zoom or playback. The preview test keeps another Run product selected.

The trial is active only on the staged editor with `?metal=1`. The worker loads additional SDK files on demand and shares byte-identical files with the standard SDK, including archives with different names. Each compilation has one Isomer module graph. The worker checks the base version and the digest of the additional bytes. A mismatch requires restaging. The trial leaves command and library builds on their existing paths.

Run and Preview look for ordinary Metal or MetalKit imports in the selected source graph, or the matching Isomer and ShakerWorld view declarations. This experiment uses source patterns. Conditional branches, comments and unusual import syntax can affect selection. A shipping implementation should use the same Swift source analysis as the native host.

The full guest runs in an opaque, scripts-only iframe on the main thread. It receives the compiled Wasm and a one-use startup channel. Only prepared framework code enters the frame's scripts. The trial disables guest networking and uses in-memory guest files. It does not forward editor services, logs or automation tree events. The frame lives inside the mounted editor surface and inherits its clipping. An unrelated editor sheet may replace the browser root. After the sheet closes, the active preview can restart its last successful Wasm with fresh state. Stop discards the entire frame and cancels pending restoration. Test with trusted examples only. A guest that blocks the browser thread can stall the editor.
