import Foundation
import IsomerFFI
import ShakerMedia

@ExportedEnum
public enum BrowserProjectKey: String { case projectHost }

/// Only Shaker gets this service. A project run never receives the picker
/// or any handles to the selected files.
@ExportedInterface(namespace: "shaker_web")
public protocol BrowserProjectService {
    func choose() -> Bool
    func chooseZIP() -> Bool
    func chooseMedia(image: Bool) -> Bool
    func pictureRGB(bytes: [UInt8], sourceWidth: Int32, sourceHeight: Int32,
                    width: Int32, height: Int32) async throws -> [UInt8]
    func chooseOffice(format: String) -> Bool
    func previewPicture(bytes: [UInt8], width: Int32, height: Int32, shrink: Bool) async throws -> String
    func releasePicture(url: String)
    func playMedia(base64: String) async throws
    func stopMedia()
    func processAudio(id: String, input: String, preview: Bool) async throws -> String
    func nextAudioProgress(id: String, after: Double) async throws -> Double
    func cancelAudio(id: String)
    func downloadMedia(image: Bool, base64: String)
    func downloadOffice(name: String, base64: String) -> Bool
    func examplesZIP() async throws -> String
    func examples(index: String, text: String, restoring: Bool) async throws -> String
    func downloadZIP(name: String, base64: String)
    func listing() async throws -> String
    func read(index: Int32) async throws -> String
    func releaseSelection()
    func revealFile(folder: String, slot: Int32, compact: Bool)
    func watchSourceEditor(folder: String)
    func mouseActivation() -> Bool
    func createSources(folder: String, text: String) async throws
    func readSources(folder: String, slots: String) async throws -> String
    func verifyTool(folder: String, slot: Int32, snapshot: String, module: [UInt8]) async throws -> Bool
    func replaceSource(folder: String, slot: Int32, expected: String, source: String) async throws -> Bool
    func replaceChecked(folder: String, slot: Int32, snapshot: String, source: String) async throws -> Bool
    func publishedPaths(folder: String) async throws -> String
    func publishMember(folder: String, publication: String) async throws -> Bool
    func removeSources(folder: String) async throws
    func downloadSource(name: String, text: String)
    func compileStandalone(source: String) async throws -> String
    func compileTarget(sources: String) async throws -> String
    func compileLibrary(module: String, sources: String) async throws -> String
    func compileCommand(id: String, main: Int32, sources: String) async throws -> String
    func interactiveCommands() -> Bool
    func startCommand(id: String, title: String, input: String) -> Bool
    func nextCommandEvent(id: String) async throws -> String
    func commandInput(id: String, line: String, eof: Bool) -> Bool
    func stopCommand(id: String)
}

@MainActor
enum BrowserProjectHost {
    static let service: (any BrowserProjectService)? = {
        (dependencies[BrowserProjectKey.projectHost] as? () -> any BrowserProjectService)?()
            ?? dependencies[BrowserProjectKey.projectHost] as? any BrowserProjectService
    }()

    // Open synchronously while the browser still recognizes the user gesture.
    static func pickMedia(image: Bool) -> (@MainActor () async throws -> Data?)? {
        guard let picker = service, picker.chooseMedia(image: image) else { return nil }
        let read = selectedFile(picker) { size in
            guard (1...MediaDocument.resourceByteLimit).contains(size) else { throw MediaFailure.limit }
        }
        guard image else { return read }
        return {
            guard let bytes = try await read() else { return nil }
            if bytes.starts(with: "BM".utf8) { return bytes }
            // Reject unsupported formats and oversized headers before the
            // browser decodes compressed pixels. BMP remains byte-for-byte.
            guard let (w, h) = try? SlideElement.imageSize(bytes) else { throw MediaFailure.invalidImage }
            let longest = max(w, h), side = min(864, longest)
            let width = max(1, (w * side + longest / 2) / longest)
            let height = max(1, (h * side + longest / 2) / longest)
            let result = try await picker.pictureRGB(bytes: Array(bytes), sourceWidth: Int32(w), sourceHeight: Int32(h),
                                                     width: Int32(width), height: Int32(height))
            try Task.checkCancellation()
            // The first byte records whether the browser applied a quarter
            // turn for camera orientation. All other bytes are packed RGB.
            guard result.count == width * height * 3 + 1, result[0] <= 1 else { throw MediaFailure.invalidImage }
            let rotated = result[0] == 1
            return try RGBImage(width: rotated ? height : width, height: rotated ? width : height,
                                pixels: Array(result.dropFirst())).bmp()
        }
    }

    static func pickOffice(format: OfficeFormat) -> (@MainActor () async throws -> Data?)? {
        guard let picker = service, picker.chooseOffice(format: format.rawValue) else { return nil }
        return selectedFile(picker) { try OfficeFileIssue.checkSize($0, format: format) }
    }

    private static func selectedFile(
        _ picker: any BrowserProjectService, check: @escaping (Int) throws -> Void
    ) -> @MainActor () async throws -> Data? {
        return {
            defer { picker.releaseSelection() }
            let listing = try await picker.listing()
            guard !listing.isEmpty else { return nil }
            let entries = try JSONDecoder().decode([BrowserSelection.Entry].self, from: Data(listing.utf8))
            guard entries.count == 1, let file = entries.first else { throw BrowserSelection.Failure.invalid }
            try check(file.size)
            let text = try await picker.read(index: 0)
            guard let bytes = Data(base64Encoded: text), bytes.count == file.size else {
                throw BrowserSelection.Failure.encoding
            }
            return bytes
        }
    }

    static func collect(_ picker: any BrowserProjectService, archive: Bool = false) async throws -> (BrowserFolder, String)? {
        defer { picker.releaseSelection() }
        let result = try await picker.listing()
        guard !result.isEmpty else { return nil }
        let entries = try JSONDecoder().decode([BrowserSelection.Entry].self, from: Data(result.utf8))
        if archive {
            guard entries.count == 1, let entry = entries.first,
                  (0...BrowserPackage.byteLimit).contains(entry.size) else { throw BrowserPackage.invalid }
            let data = try await picker.read(index: 0)
            guard let bytes = Data(base64Encoded: data), bytes.count == entry.size else { throw BrowserPackage.invalid }
            let archive = try BrowserPackage(bytes)
            return (try await archive.copy(in: ShakerFiles.root, sources: .browser), archive.title)
        }
        let selection = try BrowserSelection(entries)
        let folder = try await BrowserFolder.copy(selection, in: ShakerFiles.root, sources: .browser) { index in
            let bytes = try await picker.read(index: Int32(index))
            guard let data = Data(base64Encoded: bytes) else { throw BrowserSelection.Failure.encoding }
            return data
        }
        return (folder, selection.title)
    }

    static func examples(reusing current: BrowserFolder?, restoring: Bool) async throws -> BrowserFolder? {
        guard let service else { throw BrowserSelection.Failure.storage }
        return try await BrowserPackage.install(in: ShakerFiles.root, sources: .browser,
                                                reusing: current, restoring: restoring) {
            guard let encoded = try? await service.examplesZIP(), let zip = Data(base64Encoded: encoded) else {
                throw BrowserPackage.Failure("Examples couldn’t load. Check your connection and choose Open Examples to retry.")
            }
            return zip
        } resolve: { index, files, restoring in
            do { return try await service.examples(index: index, text: files, restoring: restoring) }
            catch { throw BrowserSelection.Failure.storage }
        }
    }
}

extension BrowserSources {
    @MainActor
    private static func host() throws -> any BrowserProjectService {
        guard let service = BrowserProjectHost.service else { throw BrowserSelection.Failure.storage }
        return service
    }

    static let browser = BrowserSources(
        create: { folder, files in
            let json = try JSONEncoder().encode(files)
            try await host().createSources(folder: folder, text: String(decoding: json, as: UTF8.self))
        },
        readMany: { folder, slots in
            let json = try JSONEncoder().encode(slots)
            let values = try await host().readSources(folder: folder, slots: String(decoding: json, as: UTF8.self))
            return try JSONDecoder().decode([String].self, from: Data(values.utf8))
        },
        replace: { folder, slot, expected, text in
            try await host().replaceSource(folder: folder, slot: Int32(slot), expected: expected, source: text)
        },
        replaceChecked: { folder, slot, revision, source in
            let data = try JSONEncoder().encode(revision)
            return try await host().replaceChecked(folder: folder, slot: Int32(slot),
                snapshot: String(decoding: data, as: UTF8.self), source: source)
        },
        remove: { folder in try await host().removeSources(folder: folder) },
        publishedPaths: { folder in
            let json = try await host().publishedPaths(folder: folder)
            return json.isEmpty ? nil : try JSONDecoder().decode([String].self, from: Data(json.utf8))
        },
        publish: { folder, publication in
            let data = try JSONEncoder().encode(publication)
            return try await host().publishMember(folder: folder, publication: String(decoding: data, as: UTF8.self))
        }
    )
}
