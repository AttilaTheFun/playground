#if canImport(ShakerEditor) && canImport(ShakerMedia)
import ShakerEditor
import ShakerMedia
import SwiftUI

extension DeckEditor {
    struct WordDraft {
        let deck: Deck
        let at: Deck.Selection
        var value: SlideElement
        var query = "" {
            didSet {
                if query != oldValue { match = nil; missing = false }
            }
        }
        var match: SlideElement.Words?
        var missing = false

        mutating func find() {
            match = SlideElement.Words(query, in: value, startingAt: match?.end ?? 0)
            missing = match == nil
        }

        mutating func setLink(_ text: String) {
            guard var selection = match else { return }
            selection.link = text.isEmpty ? nil : text
            match = selection
            value = selection.element
        }

        var validLinks: Bool {
            value.runs.allSatisfy { run in
                guard run.link != nil else { return true }
                switch run.destination {
                case .web, .email: return true
                case .slide(let number): return number <= deck.slides.count
                default: return false
                }
            }
        }

        mutating func apply(_ change: SlideElement.TextChange) {
            guard var selection = match else { return }
            selection.apply(change)
            match = selection
            value = selection.element
        }
    }

    @ViewBuilder func wordControls(_ draft: WordDraft) -> some View {
        heading("Style Words", close: false)
        HStack {
            Button("Cancel") { words = nil; issue = nil }
                .accessibilityIdentifier("deck-words-cancel")
            Spacer()
            Button("Apply") {
                if commit(.replace(draft.value), original: draft.deck, at: draft.at) { words = nil }
            }
            .disabled(draft.deck != deck || !draft.validLinks)
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("deck-words-apply")
        }
        if draft.deck != deck {
            Text("The slides changed. Cancel and select the text again.")
                .font(.callout).foregroundColor(.orange)
        } else {
            if !draft.validLinks {
                Text("Enter a web link, a mailto address or an existing slide such as #slide:1.")
                    .font(.callout).foregroundColor(.orange)
            }
            TextField("Find words", text: Binding(get: { words?.query ?? "" }, set: { if draft.validLinks { words?.query = $0 } }))
                .onSubmit { if draft.validLinks { words?.find() } }
                .accessibilityIdentifier("deck-words-input")
            Button(draft.match == nil ? "Find" : "Find Next") { words?.find() }
                .disabled(draft.query.isEmpty || !draft.validLinks)
                .accessibilityIdentifier("deck-words-find")
            if let match = draft.match {
                Text(verbatim: match.excerpt)
                    .font(.callout).lineLimit(4).accessibilityIdentifier("deck-words-match")
                TextField("https://, mailto: or #slide:1", text: Binding(
                    get: { words?.match?.link ?? "" }, set: { words?.setLink($0) }))
                    .accessibilityLabel("Link for selected words")
                    .accessibilityIdentifier("deck-words-link")
                typeControls(match.style) { change in words?.apply(change) }
                    .id(match.end)
            } else if draft.missing {
                Text("No matching words in this text box.").font(.callout)
            } else {
                Text("Find a word or phrase in this text box. Apply saves all styling in one edit.")
                    .font(.callout).foregroundColor(.secondary)
            }
        }
    }

    func typeControls(_ style: TextRun, change: @escaping (SlideElement.TextChange) -> Void) -> some View {
        let bold = style.bold == true, italic = style.italic == true
        let underline = style.underline == true, strike = style.strike == true
        return VStack(alignment: .leading, spacing: 10) {
            DeckNumber(title: "Type size", value: style.size ?? 24, step: 2, range: 1...4000) { size in
                change(.size(size))
            }
            HStack(spacing: 6) {
                choice("Bold", bold) { change(.bold(!bold)) }
                choice("Italic", italic) { change(.italic(!italic)) }
            }
            HStack(spacing: 6) {
                choice("Underline", underline) { change(.underline(!underline)) }
                choice("Strike", strike) { change(.strike(!strike)) }
            }
            DeckColors(label: "Text", value: style.color) { value in
                if let value { change(.color(value)) }
            }
        }
    }
}

struct SlideMargins: View {
    let item: SlideElement
    let change: (SlideElement.TextInsets) -> Void
    @State private var expanded = false

    var body: some View {
        let margins = item.textInsets
        VStack(alignment: .leading, spacing: 8) {
            Button(expanded ? "Hide Text Margins" : "Text Margins…") { expanded.toggle() }
                .accessibilityIdentifier("deck-margins")
            if expanded {
                margin("Left", \.left, item.width - margins.right)
                margin("Right", \.right, item.width - margins.left)
                margin("Top", \.top, item.height - margins.bottom)
                margin("Bottom", \.bottom, item.height - margins.top)
            }
            if !item.text.isEmpty && (item.textWidth <= 0 || item.textHeight <= 0) {
                Text("Reduce text margins or enlarge the box to show the text.")
                    .font(.caption).foregroundColor(.orange)
            }
        }
    }

    private func margin(_ title: String, _ key: WritableKeyPath<SlideElement.TextInsets, Double>,
                        _ available: Double) -> some View {
        let value = item.textInsets[keyPath: key]
        let upper = max(value, available - 1, 0)
        return DeckNumber(title: title, value: value, step: 2, range: 0...upper) { next in
            var margins = item.textInsets
            margins[keyPath: key] = next
            change(margins)
        }
    }
}
#endif
