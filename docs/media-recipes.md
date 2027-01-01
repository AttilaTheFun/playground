# Editing a package resource

An image or sound can have several recipes that read the same original file. A recipe stores the project-relative path and an ordered list of effects. Editing the recipe never writes to the referenced file.

Save the following Swift declarations in separate files in your target. The editor recognizes one complete, literal recipe per file. Include the image or audio editor in `Editor.swift` if the project has a custom editor list.

```swift
import ShakerEditor
import ShakerMedia

#Editor("Image") {
    ImageRecipe(
        source: .resource("Sources/Viewer/Resources/Tile.bmp"),
        effects: [.rotateRight, .contrast(1.2)],
        frozen: nil
    )
}
```

```swift
import ShakerEditor
import ShakerMedia

#Editor("Audio") {
    AudioRecipe(
        source: .resource("Resources/Viewer/Tap.wav"),
        effects: [.gain(0.6), .fadeOut(0.15)],
        frozen: nil
    )
}
```

Choose the recipe in **Content** to render the result. **Freeze** locks editing and saves the rendered result alongside the original path and effects. **Unfreeze** restores the editing controls. **Flatten…** asks for confirmation before replacing the recipe’s input with the rendered result and removing the effects. The original file stays in the package.

## Save a rendered resource

Open the complete package folder in a host that supports resource writes. The editor indicates when Freeze and Flatten will create a resource file. For `Sources/Viewer/Tile.swift`, Shaker looks for an existing `Resources/Viewer`, `Sources/Viewer/Resources` or `Resources` directory. A matching SwiftPM resource rule takes precedence. Shaker leaves the manifest and directory structure intact.

Each operation saves a new, read-only BMP or WAV with a unique name. For example, a frozen recipe can contain these three arguments.

```swift
source: .resource("Sources/Viewer/Resources/Tile.bmp"),
effects: [.rotateRight],
frozen: .resource("Sources/Viewer/Resources/Render-773182b9-8493-42ef-8c4c-724640ed352e.bmp")
```

Shaker verifies the file before changing the Swift draft. Save the draft to keep its new reference. Undo restores the previous instructions and leaves all files on disk so Redo can reopen them. If an edit conflicts with another change after publication, the new file may remain unreferenced. Check other recipes and saved versions before removing it.

Without a resource destination or on a host that only edits Swift, Freeze and Flatten embed the render in the recipe. A failed resource write leaves the draft unchanged. Source ZIP export includes BMP and WAV files.

In the browser use **Open Swift ZIP…** to bring the original resources along. The ordinary folder picker only copies Swift files. **Download Swift ZIP** preserves the resource bytes while keeping recipe edits. Use **Download BMP** or **Download WAV** for an individual rendered asset.

## Use a bundled resource in SwiftPM

Shaker paths start at the package root. A SwiftPM resource rule is relative to its target. To package `Sources/Viewer/Resources/Tile.bmp`, add `resources: [.copy("Resources")]` to the `Viewer` target and make that target depend on `ShakerMedia`. SwiftPM then supplies `Bundle.module` to the target. A directory at the package root such as `Resources/Viewer` needs its own explicit packaging arrangement.

This example uses the recipe API directly in a command-line target. It maps the logical path to a known bundle entry. A missing entry or a resource over the size limit stops the render.

```swift
import Foundation
import ShakerMedia

let recipe = ImageRecipe(
    source: .resource("Sources/Viewer/Resources/Tile.bmp"),
    effects: [.rotateRight]
)
let result = try recipe.resolving { path in
    guard path == "Sources/Viewer/Resources/Tile.bmp",
          let url = Bundle.module.url(
            forResource: "Tile", withExtension: "bmp", subdirectory: "Resources"
          ) else { throw MediaFailure.missingResource }
    let file = try FileHandle(forReadingFrom: url)
    defer { try? file.close() }
    return try file.read(upToCount: MediaDocument.resourceByteLimit + 1) ?? Data()
}.render()
print(result.width, result.height)
```

For an 80 × 52 pixel input this prints `52 80`.

## Implement a host resolver

Parse with `try MediaDocument(swiftSource: text)` to index a file without opening any resources. Inspect `document.resourcePaths` for the input and frozen asset in that order. Call `try document.resolving(read)` or `try MediaDocument(swiftSource: text, resolving: read)` when opening the editor. The synchronous `(String) throws -> Data` callback receives one validated path per external asset. Generated and embedded inputs require no reads.

Read only exact indexed regular files inside the user's package grant. Reject links, missing members and changes to files during a read. Limit each read to `MediaDocument.resourceByteLimit + 1` bytes and reject oversize results. Resolution retains an immutable snapshot. It verifies that any frozen output matches the original and listed effects.

In a native ShakerWorkspace host, call `ProjectMediaSave.destination(for:in:)` to check availability. On an explicit action, run `try ProjectMediaSave(action, document: resolved, sourcePath: path, in: package)` off the main actor. Recheck the selection, source revision and directory grant. Adopt the returned package index while preserving current drafts and call `check(in:)` on the original and returned media snapshots. Commit `result.source` as one undoable edit and present `result.snapshot.document`.

- Paths begin with `Resources/` or `Sources/<module>/Resources/`. Use forward slashes, a maximum of 2,048 UTF-8 bytes and up to 65 nonempty components of at most 255 bytes each. Hidden components, dot segments, URLs and escapes are rejected.
- An original can occupy at most 4 MiB. Use an uncompressed, bottom-up 24-bit BMP or a mono or stereo 16-bit PCM WAV.
- Images support up to 4,096 pixels per side and 786,432 pixels total. WAV files support 8,000–96,000 Hz and up to 1,200,000 interleaved samples.
- Each Swift recipe supports up to 24 effects and 8 MiB of source including frozen output.
