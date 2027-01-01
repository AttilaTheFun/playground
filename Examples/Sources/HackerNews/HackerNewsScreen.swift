import SwiftUI

struct HackerNewsScreen: View {
    @State private var feed = Feed()

    var body: some View {
        List {
            if let message = feed.errorMessage {
                Text(message)
                Button("Try again") { Task { await feed.load() } }
            }
            ForEach(Array(feed.items.enumerated()), id: \.element.id) { rank, story in
                NavigationLink {
                    StoryView(story: story)
                } label: {
                    HStack(alignment: .top, spacing: 12) {
                        Text("\(rank + 1)").foregroundStyle(.secondary).monospacedDigit()
                        VStack(alignment: .leading, spacing: 6) {
                            Text(story.title ?? "").font(.headline)
                            if let domain = story.article?.host {
                                Text(domain).foregroundColor(.accentColor)
                            }
                            Text("▲ \(story.score ?? 0)    \(story.descendants ?? 0) comments")
                                .foregroundStyle(.secondary)
                        }
                        .font(.caption)
                    }
                    .padding(.vertical, 8)
                }
            }
        }
        .overlay { if feed.loading && feed.items.isEmpty { ProgressView("Loading top stories…") } }
        .task { if feed.items.isEmpty { await feed.load() } }
        .refreshable { await feed.load() }
        .navigationTitle("Hacker News")
    }
}

struct StoryView: View {
    let story: Item

    var body: some View {
        List {
            Section {
                Text(story.title ?? "").font(.title2.bold())
                Text("▲ \(story.score ?? 0)   by \(story.by ?? "unknown")").foregroundStyle(.secondary)
                if let text = story.text { Text(htmlToPlainText(text)) }
                if let url = story.article { Link("Read article", destination: url) }
            }
            Section("Comments") {
                ThreadView(ids: story.kids ?? [], depth: 0)
            }
        }
        .navigationTitle("Story")
    }
}

/// Nested replies load only as each disclosure opens.
struct ThreadView: View {
    let ids: [Int]
    let depth: Int
    @State private var feed = Feed()

    var body: some View {
        Group {
            if feed.loading {
                ProgressView("Loading comments…")
            } else if let message = feed.errorMessage {
                Text(message)
                Button("Try again") { Task { await feed.load(comments: ids) } }
            } else if feed.items.isEmpty {
                Text("No comments yet.").foregroundStyle(.secondary)
            } else {
                ForEach(feed.items) { item in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(item.by ?? "unknown").font(.caption.bold()).foregroundColor(.accentColor)
                        Text(htmlToPlainText(item.text ?? ""))
                        if let kids = item.kids, !kids.isEmpty, depth < 3 {
                            DisclosureGroup("Replies") {
                                ThreadView(ids: kids, depth: depth + 1)
                            }
                        }
                    }
                    .padding(.vertical, 6)
                }
            }
        }
        .task(id: ids) { await feed.load(comments: ids) }
    }
}
