#if os(iOS)
import Foundation
import ShakerDocument
import ShakerScene
import SwiftUI
import UniformTypeIdentifiers

struct SceneFile: FileDocument {
    static var readableContentTypes: [UTType] { [.data] }
    let data: Data
    let format: Format

    init(data: Data, format: Format) {
        self.data = data
        self.format = format
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.init(data: data, format: .shaker)
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct PhoneFiles: ViewModifier {
    @Bindable var session: Session

    func body(content: Content) -> some View {
        content
            .fileImporter(isPresented: $session.pickingFile, allowedContentTypes: [.data]) { result in
                session.attempt {
                    let url = try result.get()
                    let granted = url.startAccessingSecurityScopedResource()
                    defer { if granted { url.stopAccessingSecurityScopedResource() } }
                    let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
                    guard values.isRegularFile == true, let size = values.fileSize, size <= 64 * 1024 * 1024
                    else { throw CocoaError(.fileReadTooLarge) }
                    let data = try Data(contentsOf: url)
                    if session.importingHDR {
                        let map = try EnvironmentMap(hdr: data)
                        session.change(.environment(map))
                    } else {
                        try session.replace(ShakerDocument.Document.read(data))
                        session.status = "Imported " + session.scene.name
                    }
                }
            }
            .fileExporter(isPresented: $session.offeringFile, document: session.pendingFile, contentTypes: [.data],
                          defaultFilename: "Scene." + (session.pendingFile?.format.rawValue ?? "shaker")) { result in
                session.pendingFile = nil
                session.attempt { session.status = "Saved " + (try result.get()).lastPathComponent }
            } onCancellation: {
                session.pendingFile = nil
            }
    }
}
#endif
