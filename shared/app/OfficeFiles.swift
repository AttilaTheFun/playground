#if canImport(ShakerMedia)
import Foundation
#if os(macOS) || os(iOS)
import UniformTypeIdentifiers
#elseif os(Linux)
import Glibc
#endif

enum OfficeFormat: String, Sendable, CaseIterable {
    case image, pptx, docx, xlsx, csv, tsv, pdf

    var editor: String {
        switch self {
        case .pptx, .image, .pdf: "deck"
        case .docx: "document"
        case .xlsx, .csv, .tsv: "spreadsheet"
        }
    }

    var title: String {
        switch self {
        case .image: "a PNG or JPEG"
        case .pptx: "a PowerPoint presentation"
        case .docx: "a Word document"
        case .xlsx: "an Excel workbook"
        case .csv, .tsv, .pdf: "a \(rawValue.uppercased()) file"
        }
    }

    var limit: Int {
        switch self {
        case .image: 4
        case .csv, .tsv: 8
        default: 32
        }
    }

    #if os(macOS) || os(iOS)
    var type: UTType { UTType(filenameExtension: rawValue) ?? .data }
    #endif
}

/// Hosts only hand over one bounded copy. Parsing, review and committing a
/// replacement are separate actions owned by the document editor.
enum OfficeFileIssue: LocalizedError, Equatable {
    case size(OfficeFormat), changed, path, unreadable, picker, download, filename

    var errorDescription: String? {
        switch self {
        case .size(let format): "Choose \(format.title) up to \(format.limit) MiB."
        case .changed: "The file changed while opening. Choose it again."
        case .path: "Enter the full path to a local file."
        case .unreadable: "Choose a readable file. Folders and symbolic links aren’t supported."
        case .picker: "Couldn’t open the file picker. Try again."
        case .download: "Couldn’t start the download."
        case .filename: "Choose a simple filename with the correct extension."
        }
    }

    static func checkSize(_ size: Int, format: OfficeFormat) throws {
        let limit = format.limit * 1024 * 1024
        guard (1...limit).contains(size) else { throw Self.size(format) }
    }

    static func checkName(_ filename: String) throws {
        let name = filename.lowercased()
        guard filename.utf8.count <= 200, !name.hasPrefix("."),
              OfficeFormat.allCases.contains(where: { $0 != .image && name.hasSuffix("." + $0.rawValue) }),
              !name.unicodeScalars.contains(where: { $0.value < 32 || "/\\:*?\"<>|".unicodeScalars.contains($0) })
        else { throw Self.filename }
    }
}

#if !os(WASI) && !os(Android)
enum NativeOfficeFiles {
    static func read(_ url: URL, format: OfficeFormat) throws -> Data {
        try Task.checkCancellation()
        #if os(Linux)
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK | O_NOCTTY)
        guard fd >= 0 else { throw OfficeFileIssue.unreadable }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG)
        else { throw OfficeFileIssue.unreadable }
        let size = Int(clamping: info.st_size)
        try OfficeFileIssue.checkSize(size, format: format)
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        #else
        #if os(macOS) || os(iOS)
        let granted = url.startAccessingSecurityScopedResource()
        defer { if granted { url.stopAccessingSecurityScopedResource() } }
        #endif
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true, let size = values.fileSize
        else { throw OfficeFileIssue.unreadable }
        try OfficeFileIssue.checkSize(size, format: format)
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        #endif
        try Task.checkCancellation()
        let bytes = try file.read(upToCount: size + 1) ?? Data()
        guard bytes.count == size else { throw OfficeFileIssue.changed }
        return bytes
    }

    #if os(Linux) || os(Windows)
    static func localURL(_ path: String) throws -> URL {
        guard !path.utf8.contains(0) else { throw OfficeFileIssue.path }
        #if os(Windows)
        let prefix = Array(path.utf8.prefix(3))
        guard prefix.count == 3, (65...90).contains(prefix[0] & 0xdf), prefix[1] == 58,
              prefix[2] == 47 || prefix[2] == 92, !path.dropFirst(2).contains(":")
        else { throw OfficeFileIssue.path }
        #else
        guard path.hasPrefix("/") else { throw OfficeFileIssue.path }
        #endif
        return URL(fileURLWithPath: path)
    }

    static func save(_ data: Data, filename: String, in directory: URL? = nil) throws -> URL {
        try OfficeFileIssue.checkName(filename)
        try Task.checkCancellation()
        let folder = try directory ?? FileManager.default.url(
            for: .downloadsDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let destination = folder.appendingPathComponent(filename)
        for index in 1...100 {
            try Task.checkCancellation()
            let copy = index == 1 ? destination : folder
                .appendingPathComponent(destination.deletingPathExtension().lastPathComponent + " \(index)")
                .appendingPathExtension(destination.pathExtension)
            do {
                try data.write(to: copy, options: .withoutOverwriting)
                return copy
            } catch CocoaError.fileWriteFileExists where index < 100 { continue }
        }
        throw OfficeFileIssue.download
    }
    #endif
}
#endif

#if canImport(SwiftUI)
import SwiftUI

#if os(macOS) || os(iOS)
private struct OfficeOutputFile: FileDocument {
    static var readableContentTypes: [UTType] { OfficeFormat.allCases.filter { $0 != .image }.map(\.type) }
    let bytes: Data

    init(bytes: Data) { self.bytes = bytes }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw OfficeFileIssue.unreadable }
        bytes = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: bytes)
    }
}
#endif

func officeFileWork<Value: Sendable>(_ work: @escaping @Sendable () throws -> Value) async throws -> Value {
    let job = Task.detached(priority: .userInitiated) {
        try Task.checkCancellation()
        return try work()
    }
    let value = try await withTaskCancellationHandler { try await job.value } onCancel: { job.cancel() }
    try Task.checkCancellation()
    return value
}

@MainActor struct OfficeImportButton: View {
    let label: String
    let format: OfficeFormat
    var owner: String? = nil
    let load: @MainActor (Data) -> Void
    @State private var notice: String?
    @State private var reading: Task<Void, Never>?
    @State private var choosing = false
    #if os(Linux) || os(Windows)
    @State private var path = ""
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button(label, action: choose)
                .disabled(reading != nil || choosing)
                .accessibilityIdentifier("\(owner ?? format.editor)-import-\(format.rawValue)")
            if let notice { Text(verbatim: notice).font(.caption) }
        }
        .onDisappear { reading?.cancel(); reading = nil }
        #if os(macOS) || os(iOS)
        .fileImporter(isPresented: $choosing, allowedContentTypes: format == .image ? [.png, .jpeg] : [format.type],
                      allowsMultipleSelection: false) { result in
            do {
                guard let url = try result.get().first else { notice = "Import canceled."; return }
                begin { [format] in try await officeFileWork { try NativeOfficeFiles.read(url, format: format) } }
            } catch { notice = error.localizedDescription }
        } onCancellation: { notice = "Import canceled." }
        #elseif os(Linux) || os(Windows)
        .sheet(isPresented: $choosing) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Open \(format.title)").font(.headline)
                TextField("Full file path", text: $path)
                    .onSubmit(openPath)
                    .accessibilityIdentifier("\(owner ?? format.editor)-file-path")
                Text("Up to \(format.limit) MiB.").font(.caption)
                HStack {
                    Button("Cancel") { choosing = false; notice = "Import canceled." }
                        .accessibilityIdentifier("\(owner ?? format.editor)-file-cancel")
                    Spacer()
                    Button("Open", action: openPath).disabled(path.isEmpty)
                        .accessibilityIdentifier("\(owner ?? format.editor)-file-open")
                }
            }
            .padding()
        }
        #endif
    }

    private func choose() {
        notice = nil
        #if os(WASI) || os(Android)
        // Open during the actual button gesture, before starting a Task.
        guard let read = BrowserProjectHost.pickOffice(format: format) else {
            notice = OfficeFileIssue.picker.localizedDescription
            return
        }
        begin(read)
        #else
        choosing = true
        #endif
    }

    #if os(Linux) || os(Windows)
    private func openPath() {
        guard !path.isEmpty else { return }
        choosing = false
        begin { [path, format] in
            try await officeFileWork {
                try NativeOfficeFiles.read(NativeOfficeFiles.localURL(path), format: format)
            }
        }
    }
    #endif

    private func begin(_ read: @escaping @MainActor () async throws -> Data?) {
        notice = "Opening…"
        reading = Task { @MainActor in
            defer { if !Task.isCancelled { reading = nil } }
            do {
                let selected = try await read()
                try Task.checkCancellation()
                guard let bytes = selected else { notice = "Import canceled."; return }
                try OfficeFileIssue.checkSize(bytes.count, format: format)
                notice = nil
                load(bytes)
            } catch {
                if !Task.isCancelled { notice = error.localizedDescription }
            }
        }
    }
}

@MainActor struct OfficeExportButton: View {
    let label: String
    let filename: String
    var owner: String? = nil
    let produce: @Sendable () throws -> Data
    @State private var notice: String?
    @State private var writing: Task<Void, Never>?
    #if os(macOS) || os(iOS)
    @State private var file: OfficeOutputFile?
    @State private var exporting = false
    #endif

    private var format: OfficeFormat {
        OfficeFormat(rawValue: filename.split(separator: ".").last?.lowercased() ?? "") ?? .pdf
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button(label, action: save)
                .disabled(writing != nil)
                .accessibilityIdentifier("\(owner ?? format.editor)-export-\(format.rawValue)")
            if let notice { Text(verbatim: notice).font(.caption).textSelection(.enabled) }
        }
        .onDisappear { writing?.cancel(); writing = nil }
        #if os(macOS) || os(iOS)
        .fileExporter(isPresented: $exporting, document: file, contentTypes: [format.type],
                      defaultFilename: String(filename.dropLast(format.rawValue.count + 1))) { result in
            file = nil
            do { notice = "Saved " + (try result.get()).lastPathComponent }
            catch { notice = error.localizedDescription }
        } onCancellation: { file = nil; notice = "Export canceled." }
        #endif
    }

    private func save() {
        notice = "Preparing…"
        writing = Task { @MainActor in
            defer { if !Task.isCancelled { writing = nil } }
            do {
                try OfficeFileIssue.checkName(filename)
                #if os(WASI)
                guard let service = BrowserProjectHost.service,
                      service.downloadOffice(name: filename, base64: try produce().base64EncodedString())
                else { throw OfficeFileIssue.download }
                notice = "Download requested."
                #elseif os(Android)
                guard let service = BrowserProjectHost.service else { throw OfficeFileIssue.picker }
                let base64 = try await officeFileWork { [produce] in try produce().base64EncodedString() }
                let saved = try await service.downloadOffice(name: filename, base64: base64)
                if !Task.isCancelled { notice = saved ? "Saved a copy." : "Export canceled." }
                #elseif os(macOS) || os(iOS)
                file = OfficeOutputFile(bytes: try await officeFileWork(produce))
                notice = nil
                exporting = true
                #else
                let url = try await officeFileWork { [produce, filename] in
                    try NativeOfficeFiles.save(produce(), filename: filename)
                }
                notice = "Saved " + url.path
                #endif
            } catch {
                if !Task.isCancelled { notice = error.localizedDescription }
            }
        }
    }
}
#endif
#endif
