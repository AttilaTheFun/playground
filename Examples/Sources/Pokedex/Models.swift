import Foundation
import Observation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct PokemonRef: Identifiable, Hashable {
    let id: Int
    let name: String

    private static let images = "https://raw.githubusercontent.com/PokeAPI/sprites/master/sprites/pokemon"

    var sprite: URL? { PokeAPI.fixture ? nil : URL(string: "\(Self.images)/\(id).png") }
    var artwork: URL? { PokeAPI.fixture ? nil : URL(string: "\(Self.images)/other/official-artwork/\(id).png") }
}

@Observable final class PokedexStore {
    private(set) var caught: [Int: Set<String>] = [:]
    private(set) var errorMessage: String?
    private let file: URL

    init(file: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("example_application/pokedex.json")) {
        self.file = file
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        do {
            caught = try JSONDecoder().decode([Int: Set<String>].self, from: Data(contentsOf: file))
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func isCaught(_ id: Int, game: String) -> Bool { caught[id]?.contains(game) ?? false }
    func gameCount(_ id: Int) -> Int { caught[id]?.count ?? 0 }

    func toggle(_ id: Int, game: String) {
        var games = caught[id] ?? []
        if games.contains(game) {
            games.remove(game)
        } else {
            games.insert(game)
        }
        caught[id] = games.isEmpty ? nil : games
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(caught)
            #if os(WASI)
            // The browser's virtual filesystem has no temporary-file support.
            try data.write(to: file)
            #else
            try data.write(to: file, options: .atomic)
            #endif
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

enum PokeAPI {
    static let fixture = ProcessInfo.processInfo.environment["ISO_SHAKER_CANNED_NETWORK"] == "1"

    struct Index: Decodable {
        struct Entry: Decodable {
            let name: String
            let url: URL
        }
        let results: [Entry]
    }

    struct Detail: Decodable {
        struct Name: Decodable { let name: String }
        struct Kind: Decodable { let type: Name }
        struct Appearance: Decodable { let version: Name }

        let types: [Kind]
        let gameIndices: [Appearance]
        let height: Double
        let weight: Double
    }

    static func fetch<T: Decodable & Sendable>(_ path: String) async throws -> T {
        guard let url = URL(string: "https://pokeapi.co/api/v2/pokemon\(path)") else { throw URLError(.badURL) }
        let (data, response) = try await URLSession.shared.data(from: url)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 { throw URLError(.badServerResponse) }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(T.self, from: data)
    }
}

@MainActor @Observable final class PokemonListModel {
    private(set) var all: [PokemonRef] = []
    private(set) var loading = false
    private(set) var errorMessage: String?

    func load() async {
        guard all.isEmpty else { return }
        loading = true
        defer { loading = false }
        if PokeAPI.fixture {
            let names = ["bulbasaur", "ivysaur", "venusaur", "charmander", "charmeleon", "charizard",
                         "squirtle", "wartortle", "blastoise", "caterpie", "metapod", "butterfree"]
            all = names.enumerated().map { PokemonRef(id: $0.offset + 1, name: $0.element) }
            return
        }
        do {
            let index: PokeAPI.Index = try await PokeAPI.fetch("?limit=1025")
            all = index.results.compactMap { entry in
                guard let id = Int(entry.url.lastPathComponent) else { return nil }
                return PokemonRef(id: id, name: entry.name)
            }
            errorMessage = nil
        } catch {
            if !Task.isCancelled { errorMessage = error.localizedDescription }
        }
    }

    func filter(_ query: String) -> [PokemonRef] {
        query.isEmpty ? all : all.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }
}

@MainActor @Observable final class PokemonDetailModel {
    private(set) var loading = false
    private(set) var types: [String] = []
    private(set) var games: [String] = []
    private(set) var heightM = 0.0
    private(set) var weightKg = 0.0
    private(set) var errorMessage: String?

    func load(id: Int) async {
        guard !PokeAPI.fixture else { return }
        loading = true
        defer { loading = false }
        do {
            let detail: PokeAPI.Detail = try await PokeAPI.fetch("/\(id)/")
            types = detail.types.map(\.type.name)
            heightM = detail.height / 10
            weightKg = detail.weight / 10
            var seen = Set<String>()
            games = detail.gameIndices.map(\.version.name).filter { seen.insert($0).inserted }
            errorMessage = nil
        } catch {
            if !Task.isCancelled { errorMessage = error.localizedDescription }
        }
    }
}
