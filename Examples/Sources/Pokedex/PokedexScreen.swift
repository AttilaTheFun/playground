import SwiftUI

struct PokedexScreen: View {
    @State private var model = PokemonListModel()
    @State private var query = ""
    @State private var search = ""
    @State private var visibleCount = 24

    var body: some View {
        content
            .searchable(text: $query, prompt: "Search Pokémon")
            .navigationTitle("Pokédex")
            .task { await model.load() }
            .task(id: query) {
                // Filter the cached index after typing settles. Avoid starting
                // artwork requests for every intermediate spelling.
                if !query.isEmpty { try? await Task.sleep(for: .milliseconds(250)) }
                guard !Task.isCancelled else { return }
                visibleCount = 24
                search = query
            }
    }

    @ViewBuilder
    private var content: some View {
        if model.all.isEmpty && model.loading {
            VStack(spacing: 12) {
                ProgressView()
                Text("Loading Pokédex…").font(.subheadline).foregroundColor(.secondary)
            }
            .frame(maxWidth: .infinity).padding(.top, 80)
        } else {
            let matches = model.filter(search)
            List {
                if let message = model.errorMessage {
                    Text(message)
                    Button("Try again") { Task { await model.load() } }
                } else if matches.isEmpty && !search.isEmpty {
                    Text("No Pokémon found for “\(search)”.")
                    Button("Clear search") { query = "" }
                }
                ForEach(matches.prefix(visibleCount)) { pokemon in
                    NavigationLink {
                        PokemonDetailView(pokemon: pokemon)
                    } label: {
                        PokemonRow(pokemon: pokemon)
                    }
                }
                if matches.count > visibleCount {
                    Button("Show more") { visibleCount += 24 }
                }
            }
        }
    }
}

/// A stable mark while the sprite loads or when artwork is unavailable.
private struct NameBadge: View {
    let pokemon: PokemonRef
    let size: CGFloat

    var body: some View {
        let colors: [Color] = [.red, .green, .blue, .orange, .purple]
        ZStack {
            Circle().fill(colors[Int(pokemon.id.magnitude % UInt(colors.count))].opacity(0.18))
            Text(String(pokemon.name.prefix(2)).uppercased())
                .font(.system(size: size / 3, weight: .bold, design: .rounded))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct PokemonRow: View {
    let pokemon: PokemonRef
    @Environment(PokedexStore.self) private var pokedex

    var body: some View {
        HStack(spacing: 12) {
            AsyncImage(url: pokemon.sprite) { image in
                image.resizable().scaledToFit()
            } placeholder: {
                NameBadge(pokemon: pokemon, size: 48)
            }
            .frame(width: 56, height: 56)

            VStack(alignment: .leading, spacing: 2) {
                Text(capitalizeName(pokemon.name))
                    .font(.headline).foregroundColor(.primary).lineLimit(1)
                Text("#\(format3(pokemon.id))")
                    .font(.subheadline).foregroundColor(.secondary)
            }
            Spacer(minLength: 0)
            if pokedex.gameCount(pokemon.id) > 0 {
                Text("✓ \(pokedex.gameCount(pokemon.id))")
                    .font(.footnote)
                    .foregroundColor(.white)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Color.green)
                    .cornerRadius(8)
            }
        }
        .padding(.vertical, 10)
    }
}

// MARK: - Detail

struct PokemonDetailView: View {
    let pokemon: PokemonRef
    @State private var model = PokemonDetailModel()
    @Environment(PokedexStore.self) private var pokedex

    var body: some View {
        List {
            // Hero section: artwork, name, types, and size, as one grouped block.
            Section {
                VStack(alignment: .leading, spacing: 16) {
                    AsyncImage(url: pokemon.artwork) { image in
                        image.resizable().scaledToFit()
                    } placeholder: {
                        NameBadge(pokemon: pokemon, size: 132)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 220)
                    .background(Color(white: 0, opacity: 0.04))
                    .cornerRadius(16)

                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(capitalizeName(pokemon.name)).font(.title).bold()
                        Text("#\(format3(pokemon.id))").font(.title3).foregroundColor(.secondary)
                    }

                    if !model.types.isEmpty {
                        HStack(spacing: 8) {
                            ForEach(model.types, id: \.self) { type in
                                Text(capitalizeName(type))
                                    .font(.subheadline).foregroundColor(.white)
                                    .padding(.horizontal, 12).padding(.vertical, 5)
                                    .background(typeColor(type))
                                    .cornerRadius(12)
                            }
                        }
                    }

                    if model.heightM > 0 || model.weightKg > 0 {
                        HStack(spacing: 28) {
                            stat("Height", "\(model.heightM) m")
                            stat("Weight", "\(model.weightKg) kg")
                        }
                    }
                }
                .padding(.vertical, 6)
            }

            // "Caught in" — a proper list section, one selectable row per game.
            Section("Caught in \(pokedex.gameCount(pokemon.id)) game\(pokedex.gameCount(pokemon.id) == 1 ? "" : "s")") {
                if let message = pokedex.errorMessage { Text(message).foregroundStyle(.red) }
                if model.loading && model.games.isEmpty {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Loading games…").font(.subheadline).foregroundColor(.secondary)
                    }
                } else if let message = model.errorMessage {
                    Text(message)
                    Button("Try again") { Task { await model.load(id: pokemon.id) } }
                } else if model.games.isEmpty {
                    Text("No game appearances found.")
                        .font(.subheadline).foregroundColor(.secondary)
                } else {
                    ForEach(model.games, id: \.self) { game in
                        GameRow(game: game, pokemonID: pokemon.id)
                    }
                }
            }
        }
        .navigationTitle(capitalizeName(pokemon.name))
        .task { await model.load(id: pokemon.id) }
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundColor(.secondary)
            Text(value).font(.headline)
        }
    }
}

struct GameRow: View {
    let game: String
    let pokemonID: Int
    @Environment(PokedexStore.self) private var pokedex

    var body: some View {
        let caught = pokedex.isCaught(pokemonID, game: game)
        Button {
            pokedex.toggle(pokemonID, game: game)
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(caught ? Color.green : Color(white: 0, opacity: 0.12))
                        .frame(width: 24, height: 24)
                    if caught {
                        Text("✓").font(.footnote).foregroundColor(.white)
                    }
                }
                Text(prettyGame(game)).foregroundColor(.primary)
                Spacer(minLength: 0)
            }
        }
    }
}

// MARK: - Helpers

func capitalizeName(_ name: String) -> String {
    name.split(separator: "-").map { part -> String in
        guard let first = part.first else { return "" }
        return String(first).uppercased() + part.dropFirst()
    }.joined(separator: " ")
}

func prettyGame(_ game: String) -> String {
    capitalizeName(game)
}

/// Zero-pads a Pokédex number to three digits without Foundation formatting.
func format3(_ id: Int) -> String {
    let s = String(id)
    return String(repeating: "0", count: max(0, 3 - s.count)) + s
}

func typeColor(_ type: String) -> Color {
    switch type {
    case "fire": return .orange
    case "water": return .blue
    case "grass": return .green
    case "electric": return .yellow
    case "psychic": return .pink
    case "ice": return .teal
    case "dragon": return .purple
    case "dark": return Color(white: 0.25)
    case "fairy": return .pink
    case "poison": return .purple
    case "ground", "rock": return .brown
    case "fighting": return .red
    default: return Color(white: 0.45)
    }
}
