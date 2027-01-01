#if canImport(ShakerEditor) && canImport(ShakerMedia)
import Foundation
import ShakerEditor
import ShakerMedia
import SwiftUI

@MainActor struct DocumentEditor: Editor {
    typealias Article = ShakerMedia.Document

    enum Panel: String, CaseIterable { case write, insert, page, files }
    struct Draft {
        let original: Article
        let at: DocumentPosition
        var working: Article
    }
    struct Review {
        let original: Article
        let at: DocumentPosition
        let incoming: Article
        var page = 0
    }

    let editing: EditorBinding<Article>
    @State var selection = DocumentPosition()
    @State var panel = Panel.write
    @State var draft: Draft?
    @State var review: Review?
    @State var pending: Task<Void, Never>?
    @State var manualPage: Int?
    @State var issue: String?
    @State var paste: String?
    @State var pasteStart: Draft?
    @State var showFormat = false
    @State var find: DocumentFind?
    @State var phrase = ""
    @State var match: DocumentMatch?
    @State var expanded = false
    @State var fitWidth = false
    @State var onPaper = false
    @State var paperFocus: UUID?
    @State var pageCache = Article.LayoutCache()
    @State var frozenPages = [Article.Page]()
    @State var flow = false

    init(editing: EditorBinding<Article>) { self.editing = editing }

    var source: Article { editing.wrappedValue }
    var model: Article { draft?.working ?? source }
    var point: DocumentPosition { selection.clamped(to: model) }
    var busy: Bool { pending != nil || draft != nil || review != nil || paste != nil || find != nil }

    var body: some View {
        let visible = review?.incoming ?? (onPaper ? draft?.original : nil) ?? model
        let pages = onPaper ? frozenPages : (try? pageCache.pages(for: visible)) ?? []
        return GeometryReader { proxy in
            let wide = proxy.size.width >= 660
            let tall = proxy.size.height >= 500
            VStack(spacing: 8) {
                toolbar(narrow: proxy.size.width < 310)
                if let draft, draft.original != source {
                    Text("The document changed. Copy your edits before canceling.")
                        .font(.callout).foregroundColor(.orange)
                        .accessibilityIdentifier("document-stale")
                } else if let issue {
                    Text(verbatim: issue).font(.callout).foregroundColor(.red)
                        .accessibilityIdentifier("document-issue")
                }
                if wide {
                    HStack(alignment: .top, spacing: 14) {
                        stage(visible, pages: pages, compact: false)
                        inspector
                            .frame(width: min(380, max(296, proxy.size.width * 0.38)))
                    }
                } else if expanded {
                    stage(visible, pages: pages, compact: true)
                } else if tall {
                    let editingText = draft != nil || paste != nil || find != nil
                    let fraction: CGFloat = review != nil ? 0.5 : editingText ? 0.22 : 0.36
                    stage(visible, pages: pages, compact: true)
                        .frame(height: min(300, proxy.size.height * fraction))
                    inspector
                } else {
                    ScrollView {
                        VStack(spacing: 8) {
                            stage(visible, pages: pages, compact: true).frame(height: 210)
                            tools
                        }
                    }
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top)
        }
        .padding(10)
        .onChange(of: source) { _, latest in
            if !busy { selection = selection.clamped(to: latest) }
        }
        .modifier(SlidePictureScope())
        .onDisappear { cancelOpening() }
    }

    @ViewBuilder private func toolbar(narrow: Bool) -> some View {
        HStack(spacing: narrow ? 3 : 7) {
            if let draft {
                Button("Cancel") {
                    selection = draft.at.clamped(to: source)
                    match = nil
                    self.draft = nil
                    flow = false
                    leavePaper()
                    issue = nil
                }
                .accessibilityIdentifier("document-cancel")
                Spacer(minLength: 0)
                Text("Editing").font(.caption).foregroundColor(.secondary)
                Button("Apply") {
                    applyDraft(draft)
                }
                .buttonStyle(.borderedProminent)
                .disabled(source != draft.original)
                .accessibilityIdentifier("document-apply")
            } else if find != nil {
                Text("Find & Replace").font(.headline)
                Spacer()
                Button("Close") { find = nil; issue = nil; expanded = false }
                    .accessibilityIdentifier("document-find-close")
            } else if review != nil || pending != nil || paste != nil {
                Text(pending != nil ? "Opening Word…" : review != nil ? "Review Word" : "Paste Text")
                    .font(.headline)
                Spacer(minLength: 0)
                Button("Cancel") {
                    cancelOpening()
                    paste = nil
                    pasteStart = nil
                    review = nil
                    expanded = false
                    issue = nil
                }
                .accessibilityIdentifier("document-import-cancel")
            } else {
                if narrow {
                    VStack(spacing: 5) {
                        HStack { tab(.write); tab(.insert) }
                        HStack { tab(.page); tab(.files) }
                    }
                } else {
                    ForEach(Panel.allCases, id: \.rawValue) { item in tab(item) }
                }
                Spacer(minLength: 0)
            }
        }
        .buttonStyle(.bordered)
        .lineLimit(1)
        .frame(minHeight: 33)
    }

    private func tab(_ item: Panel) -> some View {
        Button(item.rawValue.capitalized) {
            panel = item
            expanded = false
            issue = nil
        }
        .tint(panel == item ? Color.accentColor : Color.secondary)
        .accessibilityIdentifier("document-\(item.rawValue)")
    }

    private var inspector: some View {
        ScrollView { tools }.id(panel.rawValue)
    }

    private var tools: some View {
        VStack(alignment: .leading, spacing: 10) {
            if pending != nil {
                ProgressView()
            } else if let review {
                reviewTools(review)
            } else if let find {
                findTools(find)
            } else if paste != nil {
                pasteTools
            } else {
                switch panel {
                case .write: writing
                case .page: pageTools
                case .insert: insertTools
                case .files: fileTools
                }
            }
        }
        .buttonStyle(.bordered)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(2)
    }

    private func stage(_ article: Article, pages: [Article.Page], compact: Bool) -> some View {
        let index = min(max(0, review?.page ?? manualPage ?? point.page(in: pages, model: article)), max(0, pages.count - 1))
        return VStack(spacing: 6) {
            ZStack {
                Color.secondary.opacity(0.10).cornerRadius(10)
                if pages.indices.contains(index) {
                    let paper = DocumentPaper(model: article, pages: pages, index: index,
                                              selected: review == nil ? point : nil, input: paperInput,
                                              select: { position, twice in
                        if twice { writeOnPage(position) }
                        else { choose(position) }
                        manualPage = index
                    })
                    .allowsHitTesting(!busy || onPaper)
                    GeometryReader { proxy in
                        if fitWidth && !compact {
                            ScrollView {
                                paper.frame(width: proxy.size.width,
                                            height: proxy.size.width * CGFloat(article.height / article.width))
                            }
                        } else {
                            paper
                        }
                    }
                    .padding(10)
                } else {
                    Text("Check the text, link and page sizes to restore the preview.")
                        .font(.callout).foregroundColor(.secondary).padding()
                }
            }
            HStack(spacing: 8) {
                Button(compact ? "‹" : "Back") { turn(to: index - 1, pages: pages) }
                    .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
                    .disabled(index == 0 || onPaper)
                    .accessibilityLabel("Previous page")
                    .accessibilityIdentifier("document-previous-page")
                Text(pages.isEmpty ? "—" : "\(index + 1) / \(pages.count)")
                    .font(.subheadline).foregroundColor(.secondary)
                    .accessibilityIdentifier("document-page-count")
                Button(compact ? "›" : "Next") { turn(to: index + 1, pages: pages) }
                    .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
                    .disabled(index + 1 >= pages.count || onPaper)
                    .accessibilityLabel("Next page")
                    .accessibilityIdentifier("document-next-page")
                if !compact {
                    Button(fitWidth ? "Fit Page" : "Fit Width") { fitWidth.toggle() }
                        .accessibilityIdentifier("document-zoom")
                }
                if compact {
                    Spacer(minLength: 0)
                    Button(onPaper ? "Edit Here" : expanded ? "Close" : "Enlarge") {
                        if onPaper { leavePaper() }
                        else { expanded.toggle() }
                    }
                        .accessibilityIdentifier("document-expand")
                }
            }
            .buttonStyle(.bordered)
            .lineLimit(1)
        }
    }

    func choose(_ position: DocumentPosition) {
        guard !busy else { return }
        manualPage = nil
        expanded = false
        issue = nil
        match = nil
        panel = position.block == -1 ? .page : .write
        if position.block >= 0 { selection = position.clamped(to: source) }
    }

    private func turn(to index: Int, pages: [Article.Page]) {
        guard pages.indices.contains(index) else { return }
        if review != nil { review?.page = index; return }
        manualPage = index
        if !busy, let first = pages[index].blockIndices.firstIndex(where: { $0 >= 0 }) {
            selection = .target(in: source, pages: pages, page: index, element: first)
        }
    }

    /// Typing and its associated formatting live in the same undo group.
    func stageChange(_ value: Article, original: Article, at position: DocumentPosition? = nil) {
        if draft == nil { draft = Draft(original: original, at: point, working: value) }
        else { draft?.working = value }
        if let position { selection = position.clamped(to: value) }
        issue = nil
    }

    @discardableResult
    func commit(_ value: Article, from original: Article, at position: DocumentPosition) -> Bool {
        guard original == source else {
            issue = "The document changed. Cancel and try again with the latest version."
            return false
        }
        do {
            if value != original {
                _ = try value.layout()
                // The host stores imported pictures separately. Measure the
                // path-based source here as well, even for a large first import.
                let stored = value.hasNewPictures
                    ? try value.storingPictures(in: "Resources/Writing").document : value
                _ = try stored.swiftSource()
                editing.wrappedValue = value
            }
            match = nil
            if selection.block != position.block { manualPage = nil }
            selection = position.clamped(to: value)
            issue = nil
            panel = .write
            return true
        } catch {
            issue = error.localizedDescription
            return false
        }
    }
}
#endif
