#if canImport(ShakerMedia)
import Foundation
import ShakerMedia

/// Display-only work. Neither the model nor an exporter receives this data.
struct SlidePictureRequest: Hashable, Sendable {
    let data: Data
    let edge: Int

    init(_ data: Data, pixels: CGFloat) {
        self.data = data
        // Moving the splitter or resizing an object needn't restart a decode
        // at every point. The strip needs only a small bitmap.
        self.edge = [128, 256, 512, 1024, 1536, 2048].first { CGFloat($0) >= pixels } ?? 2048
    }
}

struct SlidePictureSize: Hashable, Sendable {
    let width: Int
    let height: Int
    let shrinks: Bool

    init(_ request: SlidePictureRequest) throws {
        let (w, h) = try SlideElement.imageSize(request.data)
        let longest = max(w, h)
        let side = min(longest, request.edge)
        width = max(1, (w * side + longest / 2) / longest)
        height = max(1, (h * side + longest / 2) / longest)
        shrinks = side < longest
    }
}

/// One cache per open document. Coalesce identical requests (including
/// thumbnails from different slides), serialize decoding and discard queued
/// work when the last viewer scrolls away.
actor SlidePictureCache<Picture: Sendable> {
    struct Render: Sendable {
        let picture: Picture
        let bytes: Int
    }

    typealias Decoder = @Sendable (Data, SlidePictureSize) async -> Render?

    private struct Key: Hashable, Sendable {
        let data: Data
        let size: SlidePictureSize
        let digest: Int

        init(data: Data, size: SlidePictureSize) {
            self.data = data
            self.size = size
            var content = Hasher()
            data.withUnsafeBytes { content.combine(bytes: $0) }
            digest = content.finalize()
        }

        func hash(into hasher: inout Hasher) {
            hasher.combine(digest)
            hasher.combine(size)
        }
    }

    private let limit: Int
    private let decode: Decoder
    private var cache = [Key: Render]()
    private var recent = [Key]()
    private var used = 0
    private var waiting = [Key: [UInt64: CheckedContinuation<Picture?, Never>]]()
    private var queue = [Key]()
    private var next: UInt64 = 0
    private var working = false
    private var current: (key: Key, task: Task<Render?, Never>)?

    init(limit: Int = 48 * 1024 * 1024, decode: @escaping Decoder) {
        self.limit = max(0, limit)
        self.decode = decode
    }

    func picture(for request: SlidePictureRequest) async -> Picture? {
        guard !Task.isCancelled, let size = try? SlidePictureSize(request) else { return nil }
        let key = Key(data: request.data, size: size)
        if let hit = cache[key] {
            recent.removeAll { $0 == key }
            recent.append(key)
            return hit.picture
        }

        next &+= 1
        let id = next
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if waiting[key] == nil {
                    if max(size.width, size.height) > 256 { queue.insert(key, at: 0) }
                    else { queue.append(key) }
                }
                waiting[key, default: [:]][id] = continuation
                if !working {
                    working = true
                    Task { await drain() }
                }
            }
        } onCancel: {
            Task { await self.remove(id, for: key) }
        }
    }

    private func remove(_ id: UInt64, for key: Key) {
        guard let pending = waiting[key]?.removeValue(forKey: id) else { return }
        pending.resume(returning: nil)
        if waiting[key]?.isEmpty == true {
            waiting[key] = nil
            if current?.key == key { current?.task.cancel() }
            queue.removeAll { $0 == key }
        }
    }

    private func drain() async {
        while !queue.isEmpty {
            let key = queue.removeFirst()
            guard waiting[key] != nil else { continue }
            let task = Task.detached(priority: .userInitiated) { [decode] in
                guard !Task.isCancelled else { return nil as Render? }
                return await decode(key.data, key.size)
            }
            current = (key, task)
            let value = await task.value
            current = nil
            // Cancellation may have removed every listener, then a new
            // view may have requested the same bytes in the meantime.
            guard !task.isCancelled, let requests = waiting.removeValue(forKey: key) else { continue }
            if let value { keep(value, for: key) }
            for request in requests.values { request.resume(returning: value?.picture) }
        }
        working = false
    }

    private func keep(_ value: Render, for key: Key) {
        guard value.bytes > 0, value.bytes <= limit - key.data.count else { return }
        let cost = key.data.count + value.bytes
        while used > limit - cost || recent.count >= 128 {
            let oldest = recent.removeFirst()
            if let old = cache.removeValue(forKey: oldest) { used -= oldest.data.count + old.bytes }
        }
        recent.append(key)
        cache[key] = value
        used += cost
    }

    func clear() {
        cache.removeAll()
        recent.removeAll()
        used = 0
        queue.removeAll()
        current?.task.cancel()
        let pending = waiting
        waiting.removeAll()
        for requests in pending.values {
            for request in requests.values { request.resume(returning: nil) }
        }
    }
}
#endif
