import Foundation

/// Rank the current checkout's indexed paths, including any missing drafts
/// the editor wants to offer. Results retain the spelling used by open(_:).
public struct ProjectQuickOpen: Sendable {
    private let entries: [Entry]

    public init(paths: [String]) {
        var seen = Set<String>()
        entries = paths.compactMap { path in
            let parts = path.utf8.split(separator: 47, maxSplits: 65, omittingEmptySubsequences: false)
            guard parts.count <= 65, !path.utf8.contains(0),
                  parts.allSatisfy({ !$0.isEmpty && !$0.elementsEqual(".".utf8) && !$0.elementsEqual("..".utf8) }),
                  seen.insert(path).inserted else { return nil }
            return Entry(path)
        }
    }

    /// An empty search preserves the caller's order. Prefer an exact path,
    /// filename or stem, then prefixes, initials and compact subsequences.
    public func matches(_ query: String, limit: Int = 50) -> [String] {
        guard limit > 0 else { return [] }
        let text = Self.fold(query.trimmingCharacters(in: .whitespacesAndNewlines))
        let letters = text.unicodeScalars.filter { !$0.properties.isWhitespace }
        guard !letters.isEmpty else { return entries.prefix(limit).map(\.path) }
        let needle = Array(letters)
        let swiftName = text + ".swift"
        let hits = entries.compactMap { entry -> (String, Int, Int)? in
            guard let (rank, gap) = entry.score(text, swiftName: swiftName, needle: needle) else { return nil }
            return (entry.path, rank, gap)
        }
        return hits.sorted { a, b in
            if a.1 != b.1 { return a.1 < b.1 }
            if a.2 != b.2 { return a.2 < b.2 }
            if a.0.utf8.count != b.0.utf8.count { return a.0.utf8.count < b.0.utf8.count }
            return a.0.utf8.lexicographicallyPrecedes(b.0.utf8)
        }.prefix(limit).map(\.0)
    }

    private static func fold(_ text: String) -> String {
        #if canImport(Darwin) || canImport(FoundationInternationalization)
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        #else
        // Foundation Essentials exposes no localized folding. Keep the
        // original byte spelling in Entry.path when ignoring combining marks.
        let scalars = text.lowercased().unicodeScalars.filter { !$0.properties.isDiacritic }
        return String(String.UnicodeScalarView(scalars))
        #endif
    }

    private struct Entry: Sendable {
        let path: String
        let key: String
        let name: Substring
        let initials: String

        init(_ path: String) {
            self.path = path
            key = fold(path)
            name = key.split(separator: "/").last ?? key[...]
            let leaf = path.split(separator: "/").last ?? path[...]
            var start = true
            var letters = ""
            for character in leaf.prefix(while: { $0 != "." }) {
                let word = character.isLetter || character.isNumber
                if word && (start || character.isUppercase) { letters.append(character) }
                start = !word
            }
            initials = fold(letters)
        }

        func score(_ text: String, swiftName: String, needle: [Unicode.Scalar]) -> (Int, Int)? {
            if key == text { return (0, 0) }
            if name == text { return (1, 0) }
            if name == swiftName { return (2, 0) }
            if name.hasPrefix(text) { return (3, 0) }
            if initials == text { return (4, 0) }
            if name.contains(text) { return (5, 0) }
            if key.contains(text) { return (6, 0) }
            if let gap = gap(needle, in: name) { return (7, gap) }
            if let gap = gap(needle, in: key[...]) { return (8, gap) }
            return nil
        }

        private func gap(_ needle: [Unicode.Scalar], in candidate: Substring) -> Int? {
            var count = 0, first = 0
            for (index, scalar) in candidate.unicodeScalars.enumerated() where scalar == needle[count] {
                if count == 0 { first = index }
                count += 1
                if count == needle.count { return index + 1 - first - count }
            }
            return nil
        }
    }
}
