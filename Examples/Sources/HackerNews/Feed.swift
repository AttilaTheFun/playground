import Foundation
import Observation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The Firebase endpoint returns stories and comments in the same shape.
/// Deleted or dead items can be missing both author and text.
struct Item: Identifiable, Decodable, Sendable {
    let id: Int
    let title: String?
    let by: String?
    let text: String?
    let score: Int?
    let descendants: Int?
    let kids: [Int]?
    let url: String?

    var article: URL? {
        guard let url, let link = URL(string: url), let scheme = link.scheme?.lowercased(),
              ["http", "https"].contains(scheme), link.host != nil else { return nil }
        return link
    }
}

enum News {
    static func fetch<T: Decodable & Sendable>(_ path: String) async throws -> T {
        guard let url = URL(string: "https://hacker-news.firebaseio.com/v0/\(path).json") else {
            throw URLError(.badURL)
        }
        let (data, response) = try await URLSession.shared.data(from: url)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(T.self, from: data)
    }

    /// Keep the API's ranking even when later stories arrive first.
    static func items(_ ids: [Int]) async throws -> [Item] {
        try await withThrowingTaskGroup(of: (Int, Item?).self) { group in
            for (index, id) in ids.enumerated() {
                group.addTask { (index, try await fetch("item/\(id)")) }
            }
            var result = [Item?](repeating: nil, count: ids.count)
            for try await (index, item) in group { result[index] = item }
            return result.compactMap { $0 }
        }
    }
}

@MainActor @Observable final class Feed {
    private(set) var items: [Item] = []
    private(set) var loading = false
    private(set) var errorMessage: String?

    func load(comments: [Int]? = nil) async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        do {
            if let comments {
                items = try await News.items(Array(comments.prefix(20))).filter { $0.text != nil }
            } else {
                let ids: [Int] = try await News.fetch("topstories")
                items = try await News.items(Array(ids.prefix(30))).filter { $0.title != nil }
            }
            errorMessage = nil
        } catch {
            if !Task.isCancelled { errorMessage = error.localizedDescription }
        }
    }
}
// MARK: - Minimal HTML → plain text (HN comment bodies are HTML)

func htmlToPlainText(_ html: String) -> String {
    var out = ""
    var i = html.startIndex
    while i < html.endIndex {
        let ch = html[i]
        if ch == "<" {
            // Read the tag name; <p> becomes a paragraph break.
            var j = html.index(after: i)
            var tag = ""
            while j < html.endIndex, html[j] != ">" {
                tag.append(html[j]); j = html.index(after: j)
            }
            if tag.lowercased().hasPrefix("p") { out += "\n\n" }
            i = j < html.endIndex ? html.index(after: j) : j
        } else if ch == "&" {
            var j = html.index(after: i)
            var entity = ""
            while j < html.endIndex, html[j] != ";", entity.count < 10 {
                entity.append(html[j]); j = html.index(after: j)
            }
            if j < html.endIndex, html[j] == ";" {
                out += decodeHTMLEntity(entity)
                i = html.index(after: j)
            } else {
                out.append(ch); i = html.index(after: i)
            }
        } else {
            out.append(ch); i = html.index(after: i)
        }
    }
    return out
}

private func decodeHTMLEntity(_ e: String) -> String {
    switch e {
    case "amp": return "&"
    case "lt": return "<"
    case "gt": return ">"
    case "quot": return "\""
    case "apos", "#x27", "#39": return "'"
    case "#x2F", "#47": return "/"
    case "nbsp": return " "
    default:
        if e.hasPrefix("#x"), let code = UInt32(e.dropFirst(2), radix: 16),
           let scalar = Unicode.Scalar(code) {
            return String(Character(scalar))
        }
        if e.hasPrefix("#"), let code = UInt32(e.dropFirst()), let scalar = Unicode.Scalar(code) {
            return String(Character(scalar))
        }
        return "&\(e);"
    }
}
