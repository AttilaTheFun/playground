# TODO

Shaker's own open items (they left isomer's TODO.md with it at 0.15;
isomer's docs/open_items.md is the framework's list).

## Toolchain

- **Package the in-app Swift compiler as a reusable Swift package /
  framework.** Everything that makes `swift-frontend` + `lld` run inside
  an iOS app (tools/shaker_toolchain: the cross-compile campaign, the
  idempotent-init and signal-handler re-entry patches, the swift-syntax +
  in-process macro plugin server, the short-named embedded frameworks,
  the `iso_swiftc_main` / `iso_wasm_ld_main` entry shims, WASI sysroot +
  static stdlib data) currently lives in
  apple/shaker_ios_application. Extract it into an
  `EmbeddedSwiftCompiler` package (xcframework of the static compiler libs
  + the framework set + a resource bundle for the sysroot, with a Swift
  API: compile(sources:) → wasm / diagnostics, parse-only check) so other
  apps can compile Swift to wasm on device without repeating the campaign.
  See docs/shaker.md ("Device packaging") for the constraints the
  package has to preserve.

- **A standalone bundle-building kit for hot reloaders.** Publishing a
  version for a Shaker hot reloader (`tools/shaker/publish_hot_reload.sh`)
  needs a wasm bundle, and building one today means Shaker's own
  in-app toolchain or the Bazel tree. Neither the wasi-threads fork nor the
  isomer sources are required: the inputs are the swift.org toolchain
  (Xcode's Swift has no wasm backend), the public swiftwasm SDK
  (sysroot + static stdlib), and Isomer compiled for wasm as prebuilt
  swiftmodules/archives plus the link recipe (reactor entry, exports,
  16 MiB stack, whole-archive) — the same three pieces the Shaker embeds.
  Package them as a downloadable kit with a `build_bundle.sh` that runs the
  Shaker's two compile/link invocations, so a remote Claude Code / Codex
  session goes from `App.swift` to a published version with only that
  download. Prerequisite once public: codify the tree wire format
  (tree.fbs Patches) and the `iso_hot` export ABI with versioning, since a
  bundle must match the framework revision of the Shaker it targets
  (today: Shaker's SDK stamp); the kit should carry that revision.

## Shaker projects

- Keep the desktop agent connected to the same document, revision and Undo
  history as the person editing. Use the CLI and ordinary Git for work in
  a separate checkout.
- Make package sources, executable products, libraries and resources
  browsable in a single workspace.

## Runtime services

- More injected services beyond those in isomer's `shared/platform_services`
  (keychain, OAuth, timers, analytics, configuration, the image picker,
  device motion; the network and files are Foundation's since 0.31):
  location, camera/photos, notifications — each a swift_ffi interface
  implemented by every supporting host.
- swift_ffi: async interface methods on Swift-OWNED instances are callable
  from wasm/TS consumers only (they complete through `async_complete`);
  Kotlin/Swift-host callers and C++/Rust consumers still get a runtime
  error for them.

## CI and the proof

(Moved from isomer's TODO.md and docs/open_items.md when the Shaker left
it, at 0.47.)

- **Compiler regression coverage.** Isomer 0.44's first proof caught
  duplicate swift_ffi linkage in the SDK. Keep
  `//tests/fixtures/swiftui:compile_test` in the Linux suite. It compiles
  and links the eight self-contained Examples apps and the tap fixture
  against the Shaker SDK.
- **The Pokédex reads PokéAPI live.** Its pictures have held still so far.
- **Android's 2048, 1 px higher at 0.41 (Swift 6.4.2).** In both of isomer's
  proofs of a6ceeb16 (quick and full), its content sits 1 px above
  v0.40.1's; the web's and the iPhone's 2048 (the same project, compiled for
  wasm too) are pixel-identical. Android runs Shaker's wasm under
  WasmKit built by the Android Swift 6.4.2 toolchain, and its host measures
  with Compose: find which number moved (a float conversion in the engine,
  or a host measurement) before it hides a real change.

## Open items

- **Saved projects.** Preserve legacy source and transcripts through
  upgrades. `TemplateHistory` identifies unchanged copies of old templates.
  Older user projects may still need manual updates for Isomer API changes.
- **The macro toolchain is built outside Bazel**: `tools/browser_toolchain`'s
  scripts build the WASI compiler and `MacroPlugins.wasm`
  (ObservationMacros, SwiftMacros), and Android's prebuilt plugins are
  staged by `android/shaker_android_application/stage_toolchain.sh`; a
  toolchain bump means running them again by hand (and, for CI, the new
  archives uploaded to this repository's `compilers` release,
  `tools/ci/publish_compilers.sh`, and their SHA-256s in
  `tools/ci/stage_shaker_compilers.sh`).
