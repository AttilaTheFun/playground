#if canImport(ShakerMedia) && canImport(ShakerEditor)
import Foundation
import ShakerMedia
import SwiftUI
#if os(macOS) || os(iOS)
import UniformTypeIdentifiers
#endif

/// Keep the mixer compact even for a detailed stereo sound. The picker
/// changes only the inspector. Dragging any slider writes one source edit.
struct SynthControls: View {
    let sound: SpectralSound
    let commit: (SpectralSound) -> Void
    @State private var selection = 0

    private func update(_ change: (inout SpectralSound) -> Void) {
        var next = sound
        change(&next)
        if next != sound { commit(next) }
    }

    private func channel(_ channel: Int) -> String {
        sound.channels == 1 ? "" : (channel == 0 ? "L · " : "R · ")
    }

    private func name(_ index: Int) -> String {
        if sound.partials.indices.contains(index) {
            let tone = sound.partials[index]
            return channel(tone.channel) + "Tone \(index + 1) · " + mediaNumber(tone.frequency) + " Hz"
        }
        let band = sound.noise[index - sound.partials.count]
        return channel(band.channel) + "Noise · " + mediaNumber(band.low) + "–" + mediaNumber(band.high) + " Hz"
    }

    var body: some View {
        let count = sound.partials.count + sound.noise.count
        let index = selection < count ? selection : 0
        VStack(alignment: .leading, spacing: 12) {
            Text("Synth").font(.headline)
            Text(sound.summary).font(.caption).foregroundStyle(.secondary)
            if !sound.partials.isEmpty {
                MediaSlider("Transpose (semitones)", sound.semitones, -24...24) { value in
                    update { $0.semitones = value }
                }
            }
            if !sound.noise.isEmpty {
                MediaSlider("Noise level", sound.noiseGain, 0...4, fraction: true) { value in
                    update { $0.noiseGain = value }
                }
            }
            if count > 0 {
                Divider()
                Picker("Component", selection: Binding(get: { index }, set: { selection = $0 })) {
                    ForEach(Array(0..<count), id: \.self) { i in
                        Text(name(i)).tag(i)
                    }
                }.pickerStyle(.menu)
                component(index).id(index)
            }
        }
    }

    @ViewBuilder private func component(_ index: Int) -> some View {
        if sound.partials.indices.contains(index) {
            let tone = sound.partials[index]
            let low = max(1, tone.frequency * 0.5)
            let high = min(Double(sound.sampleRate) / 2, tone.frequency * 2)
            Picker("Waveform", selection: Binding(get: { tone.wave }, set: { wave in
                update { $0.partials[index].wave = wave }
            })) {
                ForEach(Waveform.allCases, id: \.self) { wave in
                    Text(wave.rawValue.capitalized).tag(wave)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("audio-partial-wave")
            MediaSlider("Tone frequency (Hz)", tone.frequency, low...high) { value in
                update { $0.partials[index].frequency = value }
            }
            MediaSlider("Tone level", tone.gain, 0...max(1, tone.gain), fraction: true) { value in
                update { $0.partials[index].gain = value }
            }
            Text("Edit the amplitude and pitch curves in Swift. Transpose affects every tone.")
                .font(.caption).foregroundStyle(.secondary)
        } else {
            let bandIndex = index - sound.partials.count
            let band = sound.noise[bandIndex]
            MediaSlider("Band level", band.gain, 0...max(0.2, band.gain), fraction: true) { value in
                update { $0.noise[bandIndex].gain = value }
            }
            Text("Edit the filter cutoffs and amplitude curve in Swift. Noise level affects all bands.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// A reusable Swift function is separate from the visual #Editor document.
/// Exporting it leaves both the document and its Undo history unchanged.
struct SynthExport: View {
    let recipe: AudioRecipe
    @State private var naming = false
    @State private var name = "Sample"
    @State private var notice: String?
    #if os(macOS) || os(iOS)
    @State private var file: MediaOutputFile?
    @State private var exporting = false
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if naming {
                Text("Swift function").font(.headline)
                TextField("Sound name", text: $name)
                    .plainTextEntry()
                    .accessibilityIdentifier("audio-function-name")
                Text("Call make\(name)() in a target that imports ShakerMedia. The function includes your effects and needs no WAV.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Button("Cancel") { naming = false; notice = nil }
                    Button("Save Swift", action: save)
                        .accessibilityIdentifier("audio-save-swift")
                }
            } else {
                Button("Export Swift…") { naming = true; notice = nil }
                    .accessibilityIdentifier("audio-export-swift")
            }
            if let notice { Text(verbatim: notice).font(.caption).textSelection(.enabled) }
        }
        .onChange(of: name) { _, _ in notice = nil }
        .onChange(of: recipe) { _, _ in notice = nil }
        #if os(macOS) || os(iOS)
        .fileExporter(isPresented: $exporting, document: file, contentType: .swiftSource,
                      defaultFilename: "make" + name) { result in
            file = nil
            do { notice = "Saved " + (try result.get()).lastPathComponent }
            catch { notice = error.localizedDescription }
        }
        #endif
    }

    private var filename: String { "make" + name + ".swift" }

    private func save() {
        do {
            let source = try recipe.swiftFactory(named: name)
            notice = nil
            #if os(WASI) || os(Android)
            guard let service = BrowserProjectHost.service else { throw MediaFailure.invalidSource }
            service.downloadSource(name: filename, text: source)
            #elseif os(macOS) || os(iOS)
            file = MediaOutputFile(bytes: Data(source.utf8))
            exporting = true
            #else
            let downloads = try FileManager.default.url(for: .downloadsDirectory, in: .userDomainMask,
                                                         appropriateFor: nil, create: true)
            let destination = downloads.appendingPathComponent(filename)
            try Data(source.utf8).write(to: destination, options: .withoutOverwriting)
            notice = "Saved " + destination.path
            #endif
            naming = false
        } catch { notice = error.localizedDescription }
    }
}
#endif
