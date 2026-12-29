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
    var filename = "Scene.shaker"

    init(data: Data, format: Format, name: String) {
        filename = name + "." + format.rawValue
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

private enum SceneImportError: Error, CustomStringConvertible {
    case unreadable, oversized, scene, hdr
    var description: String {
        switch self {
        case .unreadable: "Choose a readable file with a known size."
        case .oversized: "Choose a file no larger than 64 MiB."
        case .scene: "This file isn’t a valid Shaker project."
        case .hdr: "Choose a 2∶1 Radiance HDR panorama."
        }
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
                    guard values.isRegularFile == true, let size = values.fileSize else {
                        throw SceneImportError.unreadable
                    }
                    let limit = 64 * 1024 * 1024
                    guard size <= limit else { throw SceneImportError.oversized }
                    let file = try FileHandle(forReadingFrom: url)
                    defer { try? file.close() }
                    var data = Data()
                    while let chunk = try file.read(upToCount: 1024 * 1024), !chunk.isEmpty {
                        guard chunk.count <= limit - data.count else { throw SceneImportError.oversized }
                        data.append(chunk)
                    }
                    if session.importingHDR {
                        guard let map = try? EnvironmentMap(hdr: data) else { throw SceneImportError.hdr }
                        session.change(.environment(map))
                    } else if ["glb", "stl"].contains(url.pathExtension.lowercased()) {
                        try session.addModel(data, kind: url.pathExtension.lowercased())
                    } else {
                        guard let doc = try? ShakerDocument.Document.read(data) else { throw SceneImportError.scene }
                        try session.replace(doc)
                        session.status = "Imported " + session.scene.name
                    }
                }
            }
            .fileExporter(isPresented: $session.offeringFile, document: session.pendingFile, contentTypes: [.data],
                          defaultFilename: session.pendingFile?.filename) { result in
                session.pendingFile = nil
                session.attempt { session.status = "Saved " + (try result.get()).lastPathComponent }
            } onCancellation: {
                session.pendingFile = nil
            }
    }
}
#endif
