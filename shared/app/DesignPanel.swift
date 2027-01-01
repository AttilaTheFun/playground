#if canImport(ShakerEditor) && canImport(ShakerMedia)
import Foundation
import ShakerEditor
import ShakerEditorDescription
import ShakerMedia
import SwiftUI
#if canImport(ShakerWorkspace)
import ShakerWorkspace
#endif
#if os(macOS) || os(iOS)
import UniformTypeIdentifiers
#endif

/// Both project stores use the same controls. The host receives exactly one
/// model for a finished gesture and owns the resulting source transaction.
@MainActor struct DesignPanel: View {
    let document: DesignDocument
    let commit: (DesignDocument.Model) -> Void
    @State private var notice: String?
    #if os(macOS) || os(iOS)
    @State private var exporting = false
    @State private var file: DesignArchive?
    #endif

    private var name: String { document.registration == .circuit ? "Circuit" : "Part" }
    private var title: String {
        document.registration == .circuit ? "Export SVG, netlist and parts…" : "Export STL and DXF…"
    }

    var body: some View {
        VStack(spacing: 0) {
            switch document.model {
            case .circuit(let board):
                CircuitEditor(editing: EditorBinding(get: { board }, set: { commit(.circuit($0)) }))
                exportBar(enabled: board.issues.isEmpty)
            case .fabrication(let part):
                FabricationEditor(editing: EditorBinding(get: { part }, set: { commit(.fabrication($0)) }))
                exportBar(enabled: true)
            case .unsupported(let reason):
                Text(reason).font(.headline).padding()
                Text("Choose Open With → Inspector to correct the fields, or undo the last change.")
                    .foregroundStyle(.secondary).padding()
            }
        }
        .onChange(of: document) { _, _ in notice = nil }
        #if os(macOS) || os(iOS)
        .fileExporter(isPresented: $exporting, document: file, contentType: .zip, defaultFilename: name) { result in
            file = nil
            if case .failure(let error) = result { notice = error.localizedDescription }
        }
        #endif
    }

    @ViewBuilder private func exportBar(enabled: Bool) -> some View {
        Divider()
        HStack {
            if let notice { Text(verbatim: notice).font(.caption).textSelection(.enabled) }
            Spacer()
            Button(title, action: exportArchive)
                .disabled(!enabled)
                .accessibilityIdentifier("export-design")
        }.padding(10)
    }

    private func exportArchive() {
        do {
            notice = nil
            let data = try document.archive()
            #if os(WASI) || os(Android)
            guard let service = BrowserProjectHost.service else { throw ProjectExportError.changed }
            service.downloadZIP(name: name + ".zip", base64: data.base64EncodedString())
            #elseif os(macOS) || os(iOS)
            file = DesignArchive(bytes: data)
            exporting = true
            #else
            let downloads = try FileManager.default.url(for: .downloadsDirectory, in: .userDomainMask,
                                                         appropriateFor: nil, create: true)
            let destination = downloads.appendingPathComponent(name + "-" + String(UUID().uuidString.prefix(8)) + ".zip")
            try data.write(to: destination, options: .withoutOverwriting)
            notice = "Saved " + destination.path
            #endif
        } catch { notice = error.localizedDescription }
    }
}

#if os(iOS) || os(macOS)
private struct DesignArchive: FileDocument {
    static var readableContentTypes: [UTType] { [.zip] }
    let bytes: Data

    init(bytes: Data) { self.bytes = bytes }

    init(configuration: ReadConfiguration) throws {
        guard let contents = configuration.file.regularFileContents else { throw ProjectExportError.unsafePath }
        bytes = contents
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: bytes)
    }
}
#endif
#endif
