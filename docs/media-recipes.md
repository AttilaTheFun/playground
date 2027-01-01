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

For Sound Reconstruction and Live Trace, reopening a frozen recipe uses the saved sound or drawing. This also applies if a later effect turned it into samples or pixels. Shaker checks the saved data and the recipe separately, without running the tool. If the original changes, the frozen result stays the same. This version does not store a fingerprint of the original or warn about changes. Choose **Unfreeze** to use the current input, then **Freeze** again to keep the new result.

## Turn a WAV into editable Swift

1. Open **Chime** in a Creative Album or create a sound with **New Media…**. Unfreeze it first if it is locked.
2. Choose **Analyze WAV…** and pick a file. On Linux, enter its full path and confirm the selection. This reads the recording locally without adding it to the project. To keep the WAV in the project, import it first and choose **Analyze Current Input**.
3. Switch between **Original** and **Synth** and press **Play**. The comparison uses the dry input so you can hear what the reconstruction changed. **Cancel** leaves your recipe alone.
4. Choose **Use Synth** to replace just the input in one undoable edit. The same effects now run on the synth. The original file stays unchanged.
5. Use **Transpose** for all tones or choose a **Component** to change its waveform, frequency or level. **Noise level** controls all noise bands. In **Swift Source**, edit the amplitude envelopes, pitch curves, filter cutoffs and starting phases. Keep the file as a single literal recipe to switch back to the visual editor.

**Compact** starts with a small, editable patch. For most recordings it aims for 10% of decoded PCM size, with a 4 KiB minimum allowance. It normally stops at 48 KiB, or 96 KiB for long bass resonances. **Balanced** retains more of each curve. Both allow up to 24 tones per channel. **Detailed** allows 32 and can produce a Swift file almost as large as a short recording. Compare the displayed size and sound at each setting. More detail does not guarantee a better match.

Shaker looks for simple waveforms and stationary tones, measures overlapping windows of each channel with a fast Fourier transform, then follows peaks over time. It can fit very short strikes and slower, beating bass notes separately. Filtered noise represents the remaining texture. The model keeps the duration, sample rate and channel count. It stores neither the waveform nor a path to the input.

The **waveform match** compares every decoded 16-bit sample before effects. At 90%, the squared error adds up to one tenth of the input energy. Only zero differences earn the exact label. The frequency comparison looks at the energy across time, frequency bands and channels. That comparison ignores a steady recording offset. The waveform score includes it. An inverted recording can sound the same and score zero. Listen before accepting, especially for speech, noise and overlapping instruments. You can always keep the WAV. See the [measurement and reference sounds](../tools/sound_check/README.md).

### Reuse a sound in an app

After applying a synth, choose **Export Swift…**, enter a name such as `Latch` and choose **Save Swift**. Add `makeLatch.swift` to a target that depends on the `ShakerMedia` product. The exported function includes the current settings and effects. It requires neither the audio file nor the editor. Rendering is synchronous, so prepare the buffer away from the UI and the real-time audio callback.

```swift
import ShakerMedia

let originalSettings = try makeLatch().render()
let variant = try makeLatch(semitones: -3, noiseGain: 0.5).render()
let wav = variant.wav()
```

The export is an independent copy. Export again to pick up later edits. **Export WAV…** on Apple and **Download WAV** in the browser save rendered audio instead. If an existing package pins an older Shaker without `SpectralSound`, update its dependency before building a synth. Editing a sound leaves the package manifest alone.

### Analyze an input in Swift

Pass the bytes of a WAV to this function to get a visual editor document. Its `#Editor` declaration needs the `ShakerEditor` and `ShakerMedia` products.

```swift
import Foundation
import ShakerMedia

func editableSound(from wav: Data) throws -> String {
    let input = try PCMBuffer(wav: wav)
    var sound = try SpectralSound(analyzing: input, detail: .balanced)
    sound.semitones = -3
    sound.noiseGain = 0.5
    let recipe = AudioRecipe(source: .synthesized(sound))
    return try MediaDocument.audio(recipe).swiftSource()
}
```

For a library function, return `try recipe.swiftFactory(named: "Latch")` instead. For an existing unfrozen recipe with any references resolved, `try recipe.resynthesized()` keeps its effects.

Curves use ordered pairs of seconds and values. For example, `SpectralSound.curve([0: 0, 0.01: 1, 0.2: 0])` rises from silence to full level in 10 ms and fades to silence by 200 ms. Times must increase. Tone amplitudes range from −1 to 1. A negative value reverses the oscillator’s polarity, letting two close pitches beat. Noise amplitudes range from 0 to 1. Pitch values multiply a tone's base frequency. Transposition accepts −24 to +24 semitones and leaves the noise bands and duration alone.

On stereo sounds, `noiseCorrelation` controls how much noise the two channels share. A value of 1 uses the same excitation on both sides, 0 generates independent noise and −1 reverses the polarity on the right. Each side still has its own volume curves and filters.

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

## Restore an imported original

After you close the native project, show hidden files in its root and move the file named in the recovery alert (for example, `.shaker-recovery-Import-….wav`) back to its original Resources folder, removing the `.shaker-recovery-` prefix. Keep both copies if a file already occupies that path.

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
- An original can occupy at most 4 MiB. Use an uncompressed, bottom-up 24-bit BMP or a mono or stereo WAV. Images support up to 4,096 pixels per side and 786,432 pixels total.
- WAV supports 8-, 16-, 24- or 32-bit integer PCM and 32- or 64-bit IEEE float, including compatible WAVE_FORMAT_EXTENSIBLE files. Analysis, playback and WAV export use 16-bit PCM. Imports keep the original bytes.
- Audio supports 8,000–96,000 Hz and up to 1,200,000 samples across all channels. At 44.1 kHz that is about 27 seconds mono or 13.6 seconds stereo, subject to the file size limit. Analysis needs at least 16 frames and a non-silent signal.
- Each Swift recipe supports up to 24 effects and 8 MiB of source including frozen output.
