#if canImport(ShakerMedia) && canImport(ShakerEditor)
import Foundation
import ShakerMedia
import SwiftUI
#if os(macOS) || os(iOS)
import UniformTypeIdentifiers
#endif

private enum TraceFile: String, Sendable {
    case svg, swift, dxf

    func data(_ drawing: VectorImage, name: String, scale: String) throws -> Data {
        switch self {
        case .svg: return Data(try drawing.svg().utf8)
        case .swift: return Data(try drawing.swiftFactory(named: name).utf8)
        case .dxf:
            guard let millimeters = Double(scale) else { throw TraceFailure.scale }
            return try drawing.dxf(millimetersPerPixel: millimeters)
        }
    }

    #if os(macOS) || os(iOS)
    var type: UTType { UTType(filenameExtension: rawValue) ?? .data }
    #endif
}

#if os(macOS) || os(iOS)
private struct TraceDocument: FileDocument {
    static var readableContentTypes: [UTType] { [TraceFile.svg.type, TraceFile.swift.type, TraceFile.dxf.type] }
    let bytes: Data

    init(_ bytes: Data) { self.bytes = bytes }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw MediaFailure.invalidSource }
        bytes = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: bytes)
    }
}
#endif

@MainActor struct TraceExporter: View {
    let drawing: VectorImage
    @State private var name = "Drawing"
    @State private var scale = "1"
    @State private var options: TraceFile?
    @State private var writing: Task<Void, Never>?
    @State private var notice: String?
    #if os(macOS) || os(iOS)
    @State private var file: TraceDocument?
    @State private var format = TraceFile.svg
    @State private var title = ""
    @State private var exporting = false
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Export paths")
                Spacer()
                Button("SVG") { export(.svg) }.accessibilityIdentifier("image-export-svg")
                Button("Swift…") { options = .swift }
                Button("DXF…") { options = .dxf }
            }
            if let options {
                if options == .swift {
                    TextField("Name", text: $name).textFieldStyle(.roundedBorder)
                    Text("make\(name)() → VectorImage").font(.caption)
                } else {
                    TextField("Millimeters per pixel", text: $scale).textFieldStyle(.roundedBorder)
                    Text("Millimeters per pixel. Each contour becomes a closed polyline.").font(.caption)
                }
                HStack {
                    Button("Cancel") { self.options = nil }
                    Button(options == .swift ? "Save Swift" : "Save DXF") { export(options) }
                }
            }
            if let notice { Text(verbatim: notice).font(.caption) }
        }
        .disabled(writing != nil)
        .onDisappear { writing?.cancel(); writing = nil }
        #if os(macOS) || os(iOS)
        .fileExporter(isPresented: $exporting, document: file, contentTypes: [format.type],
                      defaultFilename: title) { result in
            file = nil
            do { notice = "Saved " + (try result.get()).lastPathComponent }
            catch { notice = error.localizedDescription }
        } onCancellation: { file = nil; notice = nil }
        #endif
    }

    private func export(_ kind: TraceFile) {
        notice = "Preparing…"
        writing = Task { @MainActor [drawing, name, scale] in
            defer { if !Task.isCancelled { writing = nil } }
            do {
                let data = try await officeFileWork { try kind.data(drawing, name: name, scale: scale) }
                let stem = kind == .swift ? "make" + name : "Drawing"
                #if os(macOS) || os(iOS)
                title = stem
                format = kind
                file = TraceDocument(data)
                exporting = true
                #elseif os(WASI) || os(Android)
                guard let service = BrowserProjectHost.service else { throw MediaFailure.invalidSource }
                service.downloadSource(name: stem + "." + kind.rawValue, text: String(decoding: data, as: UTF8.self))
                notice = "Download requested."
                #else
                let saved = try await officeFileWork {
                    let folder = try FileManager.default.url(for: .downloadsDirectory, in: .userDomainMask,
                                                             appropriateFor: nil, create: true)
                    for i in 1...100 {
                        try Task.checkCancellation()
                        let file = folder.appendingPathComponent(i == 1 ? stem : "\(stem) \(i)")
                            .appendingPathExtension(kind.rawValue)
                        do { try data.write(to: file, options: .withoutOverwriting); return file }
                        catch CocoaError.fileWriteFileExists where i < 100 { continue }
                    }
                    throw CocoaError(.fileWriteFileExists)
                }
                notice = "Saved " + saved.path
                #endif
                options = nil
            } catch { if !Task.isCancelled { notice = error.localizedDescription } }
        }
    }
}
#endif
