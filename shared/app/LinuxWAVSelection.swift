#if os(Linux) && canImport(ShakerMedia)
import Foundation
import Glibc
import ShakerMedia

/// Keep the exact bytes reviewed by the user, even if the path changes before confirmation.
struct LinuxWAVSelection: Sendable {
    let name: String
    let data: Data
    let sampleRate: Int
    let channels: Int
    let duration: Double

    enum Failure: LocalizedError {
        case path, unreadable, tooLarge, changed

        var errorDescription: String? {
            switch self {
            case .path: "Enter a full path starting with /."
            case .unreadable: "Choose a readable WAV file. Folders and symbolic links aren’t supported."
            case .tooLarge: "Choose a WAV file up to 4 MiB."
            case .changed: "This file changed while opening. Open it again."
            }
        }
    }

    init(path: String) throws {
        guard path.hasPrefix("/"), !path.utf8.contains(0) else { throw Failure.path }
        let fd = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK | O_NOCTTY)
        guard fd >= 0 else { throw Failure.unreadable }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG), info.st_size >= 0
        else { throw Failure.unreadable }
        let limit = MediaDocument.resourceByteLimit
        guard info.st_size <= limit else { throw Failure.tooLarge }
        let input = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        let bytes = try input.read(upToCount: Int(info.st_size) + 1) ?? Data()
        guard bytes.count <= limit else { throw Failure.tooLarge }
        guard bytes.count == info.st_size else { throw Failure.changed }
        let sound = try PCMBuffer(wav: bytes)
        name = (path as NSString).lastPathComponent
        data = bytes
        sampleRate = sound.sampleRate
        channels = sound.channels
        duration = sound.duration
    }
}
#endif
