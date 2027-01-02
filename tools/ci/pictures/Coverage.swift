import Foundation

struct Coverage {
    enum Failure: Error, Equatable {
        case missing(String), comparison(String), receipts, base
    }

    struct Release: Decodable {
        struct Asset: Decodable { let name: String }
        let tag_name: String
        let draft: Bool
        let prerelease: Bool
        let published_at: String?
        let assets: [Asset]
    }

    static func version(_ value: String) -> [Int]? {
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        let numbers = parts.compactMap { Int($0) }
        guard numbers.count == 3, numbers.allSatisfy({ $0 >= 0 }),
              numbers.map(String.init).joined(separator: ".") == value else { return nil }
        return numbers
    }

    static func previous(_ releases: [Release], below: String) throws -> String {
        guard let next = version(below) else { throw Failure.base }
        let eligible = releases.filter { release in
            guard !release.draft, !release.prerelease, release.published_at != nil,
                  release.tag_name.first == "v", let tag = version(String(release.tag_name.dropFirst())),
                  tag.lexicographicallyPrecedes(next) else { return false }
            return release.assets.contains { $0.name == "proof.zip" }
        }
        guard let tag = eligible.max(by: { ($0.published_at ?? "") < ($1.published_at ?? "") }) else {
            throw Failure.base
        }
        return tag.tag_name
    }

    static let required: Set<String> = {
        var result = Set<String>()
        let common = ["projects", "project", "editor", "game2048", "pokedex"]
        for device in ["ios/phone", "macos/window", "android/phone", "web/desktop"] {
            for screen in common { result.insert(device + "/" + screen) }
        }
        for device in ["desktop", "phone"] {
            for theme in ["light", "dark"] { result.insert("web/\(device)/homepage-\(theme)") }
        }
        return result.union([
            "ios/phone/studio", "ios/phone/terminal", "web/desktop/studio",
            "ios/phone/live-trace", "ios/phone/reconstruction",
            "web/desktop/live-trace", "web/desktop/reconstruction", "web/desktop/keyboard",
        ])
    }()

    struct Document: Decodable {
        struct Item: Decodable {
            let id: String
            let kind: String
            let sha256: String
        }
        let version: String
        let commit: String
        let items: [Item]
    }

    struct Comparison: Decodable {
        struct Proof: Decodable { let version: String, commit: String }
        struct Base: Decodable { let tag: String }
        struct Item: Decodable {
            let id: String
            let status: String
            let sha256: String?
            let note: String?
            let base: Source?
            struct Source: Decodable { let sha256: String }
        }
        let note: String?
        let proof: Proof
        let base: Base?
        let items: [Item]
    }

    /// A visual change belongs in review. A missing comparison stops the release.
    static func verify(_ document: Document, _ diff: Comparison, tag: String) throws {
        guard diff.note == nil, diff.base?.tag == tag, diff.proof.commit == document.commit,
              diff.proof.version == document.version else { throw Failure.receipts }
        let pictures = document.items.filter { $0.kind == "screen" }
        let ids = Set(pictures.map(\.id))
        guard pictures.count == ids.count else { throw Failure.receipts }
        if let missing = required.subtracting(ids).sorted().first { throw Failure.missing(missing) }
        let rows = Dictionary(grouping: diff.items, by: \.id)
        for picture in pictures {
            guard let entries = rows[picture.id], entries.count == 1, let item = entries.first,
                  item.note == nil, item.sha256 == picture.sha256, item.sha256?.count == 64,
                  item.status == "added" ? item.base == nil :
                    (["changed", "unchanged"].contains(item.status) && item.base?.sha256.count == 64)
            else { throw Failure.comparison(picture.id) }
        }
    }
}
