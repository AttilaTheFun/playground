import Foundation

/// A new immutable file in a project. A source edit is committed only once
/// every new resource and the original source have been checked.
public struct MediaResource: Equatable, Sendable {
    public let path: String
    public let bytes: Data
}

struct OfficePictures {
    private var resolved = [String: Data]()
    private var stored = [Data: String]()
    private var remaining: Int
    private(set) var files = [MediaResource]()

    init(limit: Int) { remaining = limit }

    static func checkPath(_ path: String) throws {
        guard path.utf8.count <= 2048,
              let suffix = [".png", ".jpg", ".jpeg"].first(where: path.lowercased().hasSuffix)
        else { throw MediaFailure.invalidResource }
        try MediaDocument.validatePath(path, suffix: suffix)
    }

    mutating func load(_ path: String, from read: (String) throws -> Data) throws -> Data {
        try Self.checkPath(path)
        if let data = resolved[path] { return data }
        let data = try read(path)
        try charge(data)
        resolved[path] = data
        return data
    }

    mutating func store(_ data: Data, in folder: String) throws -> String {
        if let path = stored[data] { return path }
        try charge(data)
        let suffix = data.starts(with: [137, 80, 78, 71]) ? ".png" : ".jpg"
        let path = folder + "/Picture-" + UUID().uuidString.lowercased() + suffix
        try Self.checkPath(path)
        stored[data] = path
        files.append(MediaResource(path: path, bytes: data))
        return path
    }

    private mutating func charge(_ data: Data) throws {
        guard data.count <= remaining else { throw MediaFailure.limit }
        _ = try SlideElement.imageSize(data)
        remaining -= data.count
    }
}

public extension Deck {
    var resourcePaths: [String] {
        var unique = Set<String>()
        return slides.flatMap { $0.elements.compactMap(\.resource) }.filter { unique.insert($0).inserted }
    }

    var hasNewPictures: Bool {
        slides.contains { $0.elements.contains { $0.image != nil && $0.resource == nil } }
    }

    func resolving(_ read: (String) throws -> Data) throws -> Deck {
        try validate()
        var result = self
        var pictures = OfficePictures(limit: Self.pictureBudget)
        for (page, slide) in slides.enumerated() {
            for (index, item) in slide.elements.enumerated() {
                if let path = item.resource {
                    result.slides[page].elements[index].image = try pictures.load(path, from: read)
                }
            }
        }
        try result.validate()
        return result
    }

    /// Move newly imported pictures out of the editable source expression.
    /// The host publishes the files in the granted folder before the source.
    func storingPictures(in folder: String) throws -> (deck: Deck, files: [MediaResource]) {
        try validate()
        var result = self
        var pictures = OfficePictures(limit: Self.pictureBudget)
        for (page, slide) in slides.enumerated() {
            for (index, item) in slide.elements.enumerated() {
                guard item.resource == nil, let data = item.image else { continue }
                result.slides[page].elements[index].resource = try pictures.store(data, in: folder)
            }
        }
        return (result, pictures.files)
    }
}
