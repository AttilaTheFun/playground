#if canImport(ShakerMedia)
import Foundation
#if os(macOS) || os(iOS)
import UniformTypeIdentifiers
#elseif os(Linux)
import Glibc
#endif

enum OfficeFormat: String, Sendable {
    case image

    var editor: String { "deck" }
    var title: String { "a PNG or JPEG" }
    var limit: Int { 4 }
}

/// Hosts only hand over one bounded copy. Parsing, review and committing a
/// replacement are separate actions owned by the document editor.
enum OfficeFileIssue: LocalizedError, Equatable {
    case size(OfficeFormat), changed, path, unreadable, picker

    var errorDescription: String? {
        switch self {
        case .size(let format): "Choose \(format.title) up to \(format.limit) MiB."
        case .changed: "The file changed while opening. Choose it again."
        case .path: "Enter the full path to a local file."
        case .unreadable: "Choose a readable file. Folders and symbolic links aren’t supported."
        case .picker: "Couldn’t open the file picker. Try again."
        }
    }

    static func checkSize(_ size: Int, format: OfficeFormat) throws {
        let limit = format.limit * 1024 * 1024
        guard (1...limit).contains(size) else { throw Self.size(format) }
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
    #endif
}
#endif

#if canImport(SwiftUI)
import SwiftUI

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
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.png, .jpeg],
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
#endif
#endif
