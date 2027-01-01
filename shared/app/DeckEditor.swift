#if canImport(ShakerEditor) && canImport(ShakerMedia)
import Foundation
import ShakerEditor
import ShakerMedia
import SwiftUI

/// The document is the editor binding. Each action, including a complete
/// drag or an import, makes a single change through the host's undo path.
@MainActor struct DeckEditor: Editor {
    let editing: EditorBinding<Deck>
    let host: DeckCommit.Host?

    enum Panel: Equatable { case format, layouts, insert, layers, files }
    struct Draft {
        let deck: Deck
        let at: Deck.Selection
        var text: String
    }
    struct Review {
        let original: Deck
        let at: Deck.Selection
        let incoming: Deck
        let warnings: [String]
        var index = 0
    }

    @State var selection = Deck.Selection()
    @State var panel = Panel.format
    @State var draft: Draft?
    @State var words: WordDraft?
    @State var review: Review?
    @State var pending: Task<Void, Never>?
    @State private var queue = DeckCommit()
    @State private var committing: Task<Void, Never>?
    @State var issue: String?
    @State var presenting = false

    init(editing: EditorBinding<Deck>) { self.init(editing: editing, host: nil) }

    init(editing: EditorBinding<Deck>, host: DeckCommit.Host?) {
        self.editing = editing
        self.host = host
    }

    var deck: Deck { editing.wrappedValue }
    var focus: Deck.Selection { selection.clamped(to: deck) }
    var page: Int { focus.slide }
    var slide: Slide { deck.slides[page] }
    // Relative commands follow the previous result's selection. Keep that
    // target stable while allowing more edits to the current object.
    var applying: Bool { committing != nil }
    private var busy: Bool { draft != nil || words != nil || review != nil || pending != nil }

    var body: some View {
        Group {
            if deck.slides.isEmpty {
                Text("Add a slide to the presentation.")
            } else if presenting {
                presentation
            } else {
                GeometryReader { size in
                    let wide = size.size.width >= 774
                    VStack(spacing: 8) {
                        bar(compact: size.size.width < 520)
                            .disabled(busy || applying)
                        if let issue {
                            Text(verbatim: issue).font(.callout).foregroundColor(.red)
                                .accessibilityIdentifier("deck-issue")
                        }
                        if wide {
                            HStack(alignment: .top, spacing: 12) {
                                strip(vertical: true).frame(width: 104).disabled(busy && review == nil)
                                canvas
                                inspector.frame(width: 236)
                            }
                        } else if size.size.height < 420 {
                            ScrollView {
                                VStack(spacing: 8) {
                                    compactStage(width: size.size.width)
                                    inspectorContent
                                }
                            }
                        } else {
                            compactStage(width: size.size.width)
                            inspector
                        }
                    }
                    .frame(width: size.size.width, height: size.size.height, alignment: .top)
                }
                .padding(10)
            }
        }
        .modifier(SlidePictureScope())
        .disabled(applying && busy)
        .onChange(of: deck) { _, newValue in
            selection = selection.clamped(to: newValue)
        }
        .onDisappear {
            committing?.cancel()
            queue = DeckCommit()
            committing = nil
            cancelOpening()
        }
    }

    private func bar(compact: Bool) -> some View {
        HStack(spacing: compact ? 5 : 10) {
            Button(compact ? "New" : "New Slide") { show(.layouts) }
                .accessibilityIdentifier("deck-new-slide")
            Button("Insert") { show(.insert) }
                .accessibilityIdentifier("deck-insert")
            if !compact {
                Text("Slide \(page + 1) of \(deck.slides.count)")
                    .font(.subheadline).foregroundColor(.secondary)
            }
            Spacer(minLength: 0)
            Button(compact ? "Files" : "Import & Export") { show(.files) }
                .accessibilityIdentifier("deck-files")
            Button("Present") { if !applying { presenting = true } }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("deck-present")
        }
        .buttonStyle(.bordered)
        .lineLimit(1)
        .frame(minHeight: 34)
    }

    private func compactStage(width: CGFloat) -> some View {
        VStack(spacing: 6) {
            canvas.frame(height: max(114, min(width * 0.55, 246)))
            if !busy || review != nil { strip(vertical: false).frame(height: 83) }
        }
    }

    private var canvas: some View {
        let model = deck
        let current = page
        return ZStack {
            Color.secondary.opacity(0.10).cornerRadius(9)
            if let review {
                SlidePreview(deck: review.incoming, slide: review.incoming.slides[review.index])
                    .padding(12)
            } else if busy {
                SlidePreview(deck: model, slide: draftSlide)
                    .padding(12)
            } else {
                SlidePreview(deck: model, slide: slide, selected: focus.element, select: { index in
                    guard !applying else { return }
                    selection = .init(slide: current, element: index)
                    panel = .format
                    issue = nil
                }, change: { index, updated in
                    commit(.replace(updated), original: model, at: .init(slide: current, element: index))
                })
                .id(current)
                .allowsHitTesting(!applying)
                .padding(12)
            }
        }
    }

    private var draftSlide: Slide {
        var preview = slide
        if let draft, draft.deck == deck, draft.at.slide == page, let index = draft.at.element {
            preview.elements[index].replaceText(draft.text)
        }
        if let words, words.deck == deck, words.at.slide == page, let index = words.at.element {
            preview.elements[index] = words.value
        }
        return preview
    }

    private func strip(vertical: Bool) -> some View {
        let index = review?.index ?? page
        let model = review?.incoming ?? deck
        return ScrollViewReader { reader in
            ScrollView(vertical ? .vertical : .horizontal) {
                if vertical {
                    LazyVStack(spacing: 10) { thumbnails(model, current: index) }
                } else {
                    LazyHStack(spacing: 7) { thumbnails(model, current: index) }
                }
            }
            .onChange(of: index) { _, i in reader.scrollTo(i, anchor: .center) }
            .onAppear { reader.scrollTo(index, anchor: .center) }
        }
    }

    private func thumbnails(_ model: Deck, current: Int) -> some View {
        ForEach(model.slides.indices, id: \.self) { i in
            Button {
                if review != nil { review?.index = i }
                else { jump(i) }
            } label: {
                VStack(spacing: 3) {
                    SlidePreview(deck: model, slide: model.slides[i], thumbnail: CGSize(width: 90, height: 52))
                        .background(Color.secondary.opacity(0.08))
                        .overlay {
                            RoundedRectangle(cornerRadius: 3)
                                .stroke(i == current ? Color.accentColor : Color.secondary.opacity(0.35),
                                        lineWidth: i == current ? 3 : 1)
                        }
                    Text("\(i + 1)").font(.caption.bold())
                        .foregroundColor(i == current ? .accentColor : .secondary)
                }
                .padding(3)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(applying)
            .accessibilityLabel("Slide \(i + 1)")
            .accessibilityIdentifier("deck-slide-\(i + 1)")
            .id(i)
        }
    }

    private var presentation: some View {
        VStack(spacing: 8) {
            SlidePreview(deck: deck, slide: slide)
                .background(Color.black)
                .contentShape(Rectangle())
                .onTapGesture { jump(page + 1) }
                .accessibilityIdentifier("deck-projection")
            HStack {
                Button("End") { presenting = false }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("deck-end")
                Spacer()
                Button("Back") { jump(page - 1) }
                    .keyboardShortcut(.leftArrow, modifiers: [])
                    .disabled(page == 0)
                    .accessibilityIdentifier("deck-back")
                Text("\(page + 1) / \(deck.slides.count)").font(.subheadline)
                Button("Next") { jump(page + 1) }
                    .keyboardShortcut(.rightArrow, modifiers: [])
                    .disabled(page + 1 == deck.slides.count)
                    .accessibilityIdentifier("deck-next")
            }
            .padding(.horizontal, 12).padding(.bottom, 8)
        }
    }

    func show(_ target: Panel) {
        guard !applying else { return }
        panel = panel == target ? .format : target
        issue = nil
    }

    func jump(_ index: Int) {
        guard deck.slides.indices.contains(index), !busy, !applying else { return }
        selection = .init(slide: index)
        panel = .format
        issue = nil
    }

    /// Compare against the exact revision used for any long-running edit.
    /// A result can only replace that revision, including after an MCP edit.
    func commit(_ edit: Deck.Edit, original: Deck? = nil, at position: Deck.Selection? = nil) {
        queue.enqueue(edit, original: original, at: position)
        publishEdits()
    }

    func format(_ update: @escaping (inout SlideElement) -> Void, in original: Deck, at position: Deck.Selection) {
        guard deck == original else { issue = DeckCommit.Failure.changed.localizedDescription; return }
        queue.format(update, in: original, at: position)
        publishEdits()
    }

    private func publishEdits() {
        guard committing == nil else { return }
        let edits = queue
        let snapshot = deck
        let target = focus
        let revision = host?.revision()
        let finishing = busy
        committing = Task { @MainActor in
            defer { if !Task.isCancelled { committing = nil } }
            do {
                try await edits.drain(from: snapshot, at: target, revision: revision, host: host,
                                      current: { deck }, write: { editing.wrappedValue = $0 }) { position in
                    selection = position
                    if finishing {
                        draft = nil
                        words = nil
                        review = nil
                    }
                    issue = nil
                    if !busy { panel = .format }
                }
            } catch {
                if !Task.isCancelled { issue = error.localizedDescription }
            }
        }
    }
}
#endif
