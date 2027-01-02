# Editing a package resource

An image or sound can have several recipes that read the same original file. A recipe stores the project-relative path and an ordered list of effects. Editing the recipe never writes to the referenced file.

Save the following Swift declarations in separate files in a target that depends on `ShakerEditor` and `ShakerMedia`. The editor recognizes one complete, literal recipe per file. If the project has a custom [editor list](creative-projects.md#give-each-file-the-right-tools), include `.image` or `.audio`. If `Editor.swift` sets `tools` explicitly, include `.liveTrace` or `.reconstructSound` to enable the corresponding tool.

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

1. Open **Content → Chime** in a [Creative Album](creative-projects.md#make-a-creative-album). Choose **Unfreeze** if it is locked. To try the included recording, choose **Analyze Current Input** and skip to step 3.
2. For your own recording, choose **Import WAV…**, then **Analyze Current Input** to keep the WAV in the project. For a one-time comparison choose **Analyze WAV…** instead. It reads the file locally without adding it to the project. On Linux, enter the full path when prompted.
3. A new analysis starts on **Compact**. To compare all four versions, wait for Compact, choose **Balanced**, wait for it to appear, then choose **Detailed**. Only prepared versions appear alongside **Original**. Switch while the sound plays. Level matching affects playback only.
4. Click or tap the waveform to seek. Drag to loop a passage. **Restart** plays it from the beginning and **Clear** removes the loop. Choose **Keyboard** to [play the sound as an instrument](#play-and-record-an-instrument).
5. Choose **Keep Live** for a project input or **Use Synth** for either input. Each makes one undoable edit. Listening to **Original** leaves the last synth selected. **Cancel** leaves the recipe unchanged.

**Keep Live** saves a `.reconstruct` step in the recipe, so upstream edits change the sound. **Analyze Current Input** runs before the other effects. **Add Effect → Reconstruct Sound…** runs after them and also works on a synth. To edit a reconstruction, click it in **Effects**. For a sample or tone, **Analyze Current Input** also reopens the first effect if it is a reconstruction. The comparison starts with its saved detail level and the sound at that stage. A recipe supports up to two live reconstructions.

**Use Synth** writes an editable oscillator bank in Swift. It replaces the input and any steps through the reconstruction, keeping later effects. The original resource stays in the project. An external WAV opened with **Analyze WAV…** offers only **Use Synth**, preserving the existing effect chain.

On a synth, use **Transpose** for all tones or choose a tone in **Component** to change its waveform, frequency or level. **Noise level** controls all noise bands. In **Creative Album with Swift Source**, choose **Show Source** or **Open With → Swift Source** to edit amplitude envelopes, pitch curves, filter cutoffs and starting phases. Keep the file as a single literal recipe to switch back to the visual editor.

When the comparison waveform has focus, use these keyboard controls on Apple platforms, Linux and the web.

| Key | Action |
| --- | --- |
| Space | Play again from the start of the loop or recording |
| Shift-Space | Return to that start and toggle playback |
| ↑ or ↓ | Switch versions |
| ← or → | Move the playhead by 50 ms |
| Shift-← or Shift-→ | Select from the playhead or adjust the selection |
| Escape | Clear the selection |

The player also has onscreen controls. Android has **Original**, **Synth**, **Play** and **Stop** without looping. Windows has no WAV picker or playback controls.

**Match** shows the lower of two scores. **Waveform match** compares every decoded 16-bit sample at the selected stage. At 99%, squared error totals one hundredth of the input energy. Only zero differences earn the exact label. **Noise check** measures added background noise in the worst stretch of up to 0.3 seconds. Even a high match can miss changes in tone or quiet details. Listen to the start and the fade before accepting. You can always keep the WAV. See the [measurements and reference sounds](../tools/sound_check/README.md).

The [CLI and asset MCP](wasm-tool.md#run-a-built-in-tool) report the waveform score alone. Choose the same detail level and compare the same stage of the recipe to reproduce that score. To include all active effects, use **Export WAV…** or **Download WAV** in the main preview. Exporting in **Resynthesis** saves the version you’re comparing, before later effects.

The displayed byte count is the size of a Swift recipe containing just the synth. **Compact** aims for 10% of decoded PCM size, with a 4 KiB minimum allowance. It normally stops at 48 KiB and allows up to 96 KiB for some attacks and resonance fits. **Balanced** retains more of each curve. Both start with up to 24 tones per channel. **Detailed** starts with 32 and can produce a Swift file almost as large as a short recording. Short attacks and ringing sounds can use up to 12 additional tones per channel. Compare the displayed sizes and listen to each version.

Shaker looks for simple waveforms and stationary tones, measures overlapping windows of each channel with a fast Fourier transform, then follows peaks over time. It can fit very short strikes and slower, beating bass notes separately. Filtered noise represents part of the remaining texture. The model keeps the duration, sample rate and channel count. It stores neither the waveform nor a path to the input.

### Play and record an instrument

Choose **Keyboard** in Resynthesis to play each version with the same tuning. Open **Keyboard** beside the main audio preview to play the final result, including its effects. The instrument works on Apple platforms, Linux and the web.

Shaker estimates the root pitch from the original sound. Use **−** or **+** to set its note manually and **Auto** to return to the estimate. A drum hit or noisy sample with no clear pitch starts at C4. **Sustain** searches for a steady section to loop while a key is held. Short or percussive samples may still play just once.

The Mac and iPad follow the characters on your keyboard. Linux and the browser use the physical positions of these keys on a US keyboard.

| Key | Action |
| --- | --- |
| 0–8 | Choose the octave for new notes. Press 4, then A for middle C |
| A S D F G H J K L ; ' | White keys from C through F in the next octave |
| W E T Y U O P | Black keys |
| ↑ or ↓ | Switch the active sound under the same performance |
| R | Arm or finish recording |
| Space | Play or stop the take |
| Escape | Stop all voices |

Tap or slide across the keys. On touchscreens you can hold several notes at once. **Record** starts the clock at the first note and preserves each key’s timing through release. A take can hold up to 60 seconds or 512 notes. Choose **Play** to hear it on the current version. **Swift** exports `Take.swift`, an array named `take` with pitches and start times and durations in seconds. The recording stays in the open editor. Save it before closing the editor or starting a new take.

To reuse a saved take, add `Take.swift` to a target that depends on `ShakerMedia`. The keyboard currently has no command to import a take. Pass `take` to the function below to play the same performance through another sample. Supply the sample’s root frequency in hertz. Each chunk contains interleaved stereo PCM.

```swift
import ShakerMedia

func renderTake(_ notes: [InstrumentPerformance.Note], sample: PCMBuffer,
                root: Double, write: (PCMBuffer) throws -> Void) throws {
    let voice = try SampleInstrument(buffer: sample, rootFrequency: root, sustain: true)
    var mixer = try InstrumentMixer(instruments: [voice], sampleRate: sample.sampleRate)
    try mixer.play(notes)
    while mixer.isPlaying {
        try write(mixer.render(frames: 512))
    }
}
```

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

Add `ShakerTools` and `ShakerMedia` to a target to run the same tool headlessly. Pass a WAV to this function to get a visual editor document. Its `#Editor` declaration needs the `ShakerEditor` and `ShakerMedia` products.

```swift
import Foundation
import ShakerMedia
import ShakerTools

func editableSound(from wav: Data) async throws -> String {
    let input = try PCMBuffer(wav: wav)
    var sound = try await ReconstructSound(detail: .balanced).process(input: input)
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

When [Live Trace](live-trace.md) or Reconstruct Sound is the final effect, **Freeze** and **Flatten…** keep paths or an editable synth in Swift. Add a pixel or audio effect after that tool to produce a bitmap or audio samples instead.

For pixels and samples, the editor indicates when Freeze and Flatten will create a resource file. Open the complete package folder in a host that supports resource writes. For `Sources/Viewer/Tile.swift`, Shaker looks for an existing `Resources/Viewer`, `Sources/Viewer/Resources` or `Resources` directory. A matching SwiftPM resource rule takes precedence. Shaker leaves the manifest and directory structure intact.

Each new BMP or WAV gets a unique name. For example, a frozen recipe can contain these three arguments.

```swift
source: .resource("Sources/Viewer/Resources/Tile.bmp"),
effects: [.rotateRight],
frozen: .resource("Sources/Viewer/Resources/Render-773182b9-8493-42ef-8c4c-724640ed352e.bmp")
```

Shaker verifies the file before updating the Swift source. The editor autosaves the change. Undo restores the previous instructions and leaves all files on disk so Redo can reopen them. If an edit conflicts with another change, the new file may remain unreferenced. Check other recipes and saved versions before removing it.

Without a resource destination or on a host that only edits Swift, Freeze and Flatten embed the render in the recipe. **Embed Image…** and **Embed WAV…** accept imports up to 64 KiB each. A failed resource write leaves the draft unchanged. Source ZIP export includes BMP and WAV files.

In the browser use **Open Swift ZIP…** to bring the original resources along. The ordinary folder picker only copies Swift files. **Download Swift ZIP** preserves the resource bytes while keeping recipe edits. Use **Download BMP** or **Download WAV** for an individual rendered asset.

## Keep or discard an original

Shaker keeps your imports by default. To try this in a **Creative Album**, open **Daybreak**, choose **Import Image…**, apply [Live Trace](live-trace.md), then **Flatten…**. The editable paths now stand on their own. For a WAV, open **Chime**, choose **Import WAV…**, then **Analyze Current Input** and **Use Synth**.

- On Mac, iPhone, iPad and Linux, choose **Discard Original…** and review the filename. **Move to Recovery** moves the imported copy out of `Resources` and future project ZIPs. It stays on disk as a hidden file at the project root. Use **Restore Original** while the project is open. Undo and Redo also restore it before reinstating a reference. An occupied filename stops the operation. After closing the project you can reveal hidden files, move the file back to its original folder and remove the `.shaker-recovery-` prefix.
- In the browser, choose **Download ZIP Without Original**. Only this copy leaves out the import. The browser project, its Undo history and the normal **Download Swift ZIP** still include the file.

Only the most recent import during this session is eligible. Shaker checks the saved bytes and every Swift source before proceeding. It keeps shared files and refuses packages with unknown code or incomplete inventories. This check covers up to 128 Swift files and 16 MiB of source. The native editor holds up to four originals for restoration. Keep originals needed by other versions or external projects.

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

Read only exact indexed regular files inside the user's package grant. Reject links, missing members and changes to files during a read. Limit each read to `MediaDocument.resourceByteLimit + 1` bytes and reject oversize results. Resolution retains an immutable snapshot. When the recipe uses Live Trace or Sound Reconstruction, Shaker validates the input, effects and frozen result independently. Other recipes verify the frozen result against a fresh render.

In a native ShakerWorkspace host, call `ProjectMediaSave.destination(for:in:)` to check availability. On an explicit action, run `try ProjectMediaSave(action, document: resolved, sourcePath: path, in: package)` off the main actor. Recheck the selection, source revision and directory grant. Adopt the returned package index while preserving current drafts and call `check(in:)` on the original and returned media snapshots. Commit `result.source` as one undoable edit and present `result.snapshot.document`.

- Paths begin with `Resources/` or `Sources/<module>/Resources/`. Use forward slashes, a maximum of 2,048 UTF-8 bytes and up to 65 nonempty components of at most 255 bytes each. Hidden components, dot segments, URLs and escapes are rejected.
- An original can occupy at most 4 MiB. Use an uncompressed, bottom-up 24-bit BMP or a mono or stereo WAV. Images support up to 4,096 pixels per side and 786,432 pixels total.
- WAV supports 8-, 16-, 24- or 32-bit integer PCM and 32- or 64-bit IEEE float, including compatible WAVE_FORMAT_EXTENSIBLE files. Analysis, playback and WAV export use 16-bit PCM. Imports keep the original bytes.
- Audio supports 8,000–96,000 Hz and up to 1,200,000 samples across all channels. At 44.1 kHz that is about 27 seconds mono or 13.6 seconds stereo, subject to the file size limit. Analysis needs at least 16 frames and a non-silent signal.
- Each Swift recipe supports up to 24 effects and 8 MiB of source including frozen output. A vector drawing can contain up to 2,048 paths and 16,384 commands in total.
- A synth can contain up to 128 tones, 24 noise bands and 8,192 points across all amplitude and pitch curves. Curve times must increase by at least one sample frame after rounding. The combined active intervals of all tones and noise bands can span at most 48 million frames.
- A browser project can contain 2,048 files and 16 MiB of file data, including the original assets, generated Swift and any tool modules. If Freeze would put the project over the limit, the editor leaves the recipe and Undo history unchanged. Reduce the project size or open the package on desktop to continue.
