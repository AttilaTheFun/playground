#if os(WASI) && canImport(ShakerMedia)
import IsomerFFI
import ShakerMedia

@ExportedEnum
public enum AuditionKey: String { case audition }

@ExportedInterface(namespace: "shaker_audio")
public protocol AuditionService {
    func play(id: Int32, slot: Int32, pcm: [UInt8], rate: Int32, channels: Int32, offset: Int32,
              loop: Bool, switching: Bool) -> Bool
    func position(id: Int32) -> Int32
    func stop(id: Int32)
}

@MainActor
final class AuditionOutput {
    private static let service: (any AuditionService)? = {
        (dependencies[AuditionKey.audition] as? () -> any AuditionService)?()
            ?? dependencies[AuditionKey.audition] as? any AuditionService
    }()
    private static var next: Int32 = 0
    private static var cache = [AuditionClip]()
    private static var replace = 0
    private let id: Int32

    init() {
        Self.next &+= 1
        id = Self.next
    }

    func start(_ clip: AuditionClip) throws {
        guard let service = Self.service else { throw MediaFailure.invalidAudio }
        let hit = Self.cache.firstIndex { $0.matches(clip) }
        let slot = hit ?? Self.replace
        let bytes: [UInt8] = hit == nil ? clip.samples().withUnsafeBytes { Array($0) } : []
        guard service.play(id: id, slot: Int32(slot), pcm: bytes, rate: Int32(clip.audio.sampleRate),
                           channels: Int32(clip.audio.channels), offset: Int32(clip.offset),
                           loop: clip.repeating, switching: clip.switching)
        else { Self.cache = []; Self.replace = 0; throw MediaFailure.invalidAudio }
        if hit == nil {
            if slot == Self.cache.count { Self.cache.append(clip) } else { Self.cache[slot] = clip }
            Self.replace = (slot + 1) % 4
        }
    }

    func track(_ clip: AuditionClip, progress: @escaping @MainActor @Sendable (Int) -> Void) async throws {
        guard let service = Self.service else { throw MediaFailure.invalidAudio }
        while true {
            try Task.checkCancellation()
            let current = service.position(id: id)
            if current == -1 { progress(clip.bounds.upperBound); return }
            guard current >= 0 else { throw MediaFailure.invalidAudio }
            progress(clip.bounds.lowerBound + Int(current))
            try await Task.sleep(for: .milliseconds(16))
        }
    }

    func stop() { Self.service?.stop(id: id) }
}
#endif
