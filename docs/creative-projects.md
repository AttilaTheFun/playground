# Create and edit a Swift package in Shaker

A Shaker project is a Swift package. In Finder a directory ending in `.shaker` opens as a document. Choose **Show Package Contents** to see the files. A directory without that extension works with **File → Open…**. Select the directory that contains `Package.swift`.

## Try the editors without writing code

1. Open **Examples** and choose **Content**. Open **Falling Vase** and drag a dimension in 3D Studio. One Undo reverses the whole drag.
2. In a project with Swift Source enabled, choose **Show Source**. The value is in a Swift file that you can edit in another app. Changes autosave. If the project uses Git, commit them when you are ready.
3. Use **Open With** on a document to choose another available editor. The available choices depend on the project, the selected declaration and the host.

Shaker installs Examples once as an editable package. Your copy can differ from the copy that came with the app. Open a fresh checkout of [Examples](../Examples) separately if you want to compare the two.

## Make a Creative Album

Choose **File → New Project…** on a Mac or **New Project** in the project menu. Choose **Creative Album** for visual editing or **Creative Album with Swift Source** to work in both representations. You can create and edit the album offline.

Open **Daybreak** to crop a picture or [trace it into paths](live-trace.md), **Chime** to work with a sound or **Sun Ring** to adjust a 3D model. **New Media…** starts another image or sound from a generator or a supported resource in the target. You can also add slides, documents and spreadsheets. An album is a library. It has tests and editable content and needs no app entry point.

New albums keep recipes in `Sources/CreativeAlbum`, the shared ring model in `Sources/AlbumModels` and tests in `Tests/CreativeAlbum`. Originals and new renders live in `Resources/CreativeAlbum`. SwiftPM copies that directory into the bundle, where `AlbumResources.read` looks up each file in the `CreativeAlbum` subdirectory of `Bundle.module`. Run `swift test` from the album folder to check the editors, model and bundled media.

A Swift ZIP includes the album’s source and resources. New albums created by a release use that exact Shaker version. SwiftPM downloads the dependency on the first external build unless it is already cached. Use SwiftPM for the editor macros.

In **Chime**, use **Analyze WAV…** to [turn a sample into an editable sound](media-recipes.md#turn-a-wav-into-editable-swift). Compare the original and the synth, choose **Use Synth**, then **Export Swift…** to reuse the sound in a library.

On **Sun Ring**, choose **Open With → Inspector**. Increase **Tube radius (m)** to thicken the band. **Ring radius (m)** measures from the centre of the ring to the centre of its tube. Try **Overall scale (×)** at 1.25 to enlarge the entire ring by a quarter. Open the same document in **3D Studio** to see the result.

The source for Daybreak names an original image and lists the effects in order. **Freeze** saves the result and retains the editable recipe. **Unfreeze** makes it editable again. **Flatten…** asks before replacing the original input and effects with their result. End the recipe with Live Trace to keep editable paths or Reconstruct Sound to keep an editable synth. Later pixel or audio effects produce a bitmap or audio samples. Undo restores the recipe. The original resource stays unchanged. See [image and audio recipes](media-recipes.md).

## Give each file the right tools

`Package.swift` describes products, target dependencies and resources. `Editor.swift` describes the authoring tools. Shaker reads literal declarations in these manifests without evaluating Swift. Apple’s SwiftPM ignores the separate editor manifest when building the package.

```swift
import ShakerEditorDescription

let editors = EditorConfiguration(
    editors: [.image, .audio, .studio],
    navigator: .content
)
```

Add `.source` to allow **Swift Source**. Choose `.files` for a project that should open on the file hierarchy. Changing the available editors is a presentation choice. It does not hide the files from tools with access to the directory.

A file can declare a model with `@Editable` and use the same macro to mark the properties you want to expose. Declare the type and the site in a target that imports ShakerEditor.

```swift
import ShakerEditor

@Editable
struct Torus {
    @Editable("Ring radius (m)", range: 0.3...1.4) var radius: Double = 0.6
    @Editable(range: 0.03...0.25) var tube: Double = 0.14
    @Editable("Finish") var finish: String = "Gold"
}

#Editor("Sun Ring") {
    Torus(radius: 0.72)
}
```

An instance edit changes the argument to `Torus`. A default edit changes the value after `=`. Changing the default radius leaves this instance at 0.72 until you choose **Reset**. The inspector shows **Ring radius (m)**. Source edits and editor permissions use the property name `radius`. Use `@Editable(range: nil)` for an unbounded field with an automatic label.

When the model and `#Editor` share a target, put defaults on the properties as shown. Swift checks the factory before it sees a macro-generated initializer. With `@Editable(value: 0.14) var tube: Double`, Swift can construct `Torus()` or accept all the required arguments, but a partial call such as `Torus(radius: 0.72)` can report a missing `tube` argument. The `value:` form also supports partial overrides when the model is public and imported from a separate target.

Shaker offers source changes only for the forms it understands. [3D Studio](studio-source.md) documents supported shapes and transforms. The [Wasm editor guide](wasm-editor.md) shows how to use the public Editor protocol, bind a model with `@Editing` and supply an editor from another package.

## Choose what to run

| Action | What opens |
| --- | --- |
| Build or Run | The selected product. Libraries build without launching. An app opens in a separate desktop window or a mobile or web modal. A supported command runs in a terminal. |
| Preview | One SwiftUI `#Preview` from the current source, alongside the code where space allows. |
| Edit | A visual editor for a `#Editor` declaration, from Content or the source editor. Changes go back to the authored Swift. |

The **App, Library and Command Line Tool** template makes three products. Both executables use the same library and the same bundled message.

```text
Greeting.shaker/
  Package.swift
  Editor.swift
  Sources/
    MyApp/
    MyCLI/
    ProjectLibrary/
  Resources/
    ProjectLibrary/
      Message.txt
  Tests/
    ProjectLibrary/
      GreetingTests.swift
```

SwiftPM needs the resource declaration in the owning target. Like Creative Album, this template sets the library target’s path to the package root and lists its sources and resource directory explicitly. The library reads the message through `Bundle.module`. Existing packages can continue to keep resources under their target’s source directory.

In a trusted checkout on a Mac, try the following commands from the package directory.

```sh
swift test
swift build --product MyApp
printf "Sam\n" | swift run MyCLI
```

The embedded compiler handles a subset of SwiftPM. Building a native package executes its manifest and may fetch dependencies or run build tools. Review each package and its local dependencies first. Opening a project for editing does not approve a native build. See [build and preview limits](automation.md#preview-and-run-on-apple-platforms), [desktop agents](mac-agent.md) and [exporting a project](project-export.md).
