#if canImport(ShakerEditor) && canImport(ShakerMedia)
import Foundation
import ShakerEditor
import ShakerMedia
import SwiftUI

extension DeckEditor {
    var inspector: some View {
        ScrollView { inspectorContent }.id(inspectorID)
    }

    private var inspectorID: String {
        if draft != nil { return "writing" }
        if words != nil { return "styling" }
        if review != nil { return "review" }
        if pending != nil { return "reading" }
        return "\(panel)-\(focus.element ?? -1)"
    }

    var inspectorContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let draft { writing(draft) }
            else if let words { wordControls(words) }
            else if let review { reviewControls(review) }
            else if pending != nil {
                Text("Opening presentation…").font(.headline)
                Button("Cancel") { cancelOpening() }
            } else {
                switch panel {
                case .format:
                    if let index = focus.element {
                        elementControls(slide.elements[index], index: index)
                    } else { pageControls }
                case .layouts: layoutControls
                case .insert: insertControls
                case .layers: layerControls
                case .files: fileControls
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 2)
        .disabled(applying && panel != .format)
    }

    func heading(_ title: String, close: Bool = true) -> some View {
        HStack {
            Text(verbatim: title).font(.headline)
            Spacer()
            if close {
                Button("Done") {
                    guard !applying else { return }
                    panel = .format
                    selection.element = nil
                    issue = nil
                }
                .disabled(applying)
                .accessibilityIdentifier("deck-done")
            }
        }
    }

    private var pageControls: some View {
        Group {
            heading("Slide \(page + 1)", close: false)
            HStack(spacing: 7) {
                Button("Earlier") { commit(.moveSlide(to: page - 1)) }
                    .disabled(page == 0)
                    .accessibilityIdentifier("deck-move-earlier")
                Button("Later") { commit(.moveSlide(to: page + 1)) }
                    .disabled(page + 1 == deck.slides.count)
                    .accessibilityIdentifier("deck-move-later")
            }
            HStack(spacing: 7) {
                Button("Duplicate") { commit(.duplicateSlide) }
                    .accessibilityIdentifier("deck-duplicate-slide")
                Button("Delete") { commit(.deleteSlide) }
                    .disabled(deck.slides.count == 1)
                    .accessibilityIdentifier("deck-delete-slide")
            }
            Divider()
            DeckColors(label: "Background", value: slide.background) { color in
                if let color { commit(.background(color)) }
            }
            Divider()
            Button("Objects (\(slide.elements.count))") { show(.layers) }
                .disabled(applying || slide.elements.isEmpty)
                .accessibilityIdentifier("deck-objects")
            Text("Select an object to edit it. Drag to move it or pull the corner to resize it.")
                .font(.caption).foregroundColor(.secondary)
            Divider()
            Button("Speaker Notes") {
                draft = Draft(deck: deck, at: .init(slide: page), text: slide.notes)
            }
            .disabled(applying)
            .accessibilityIdentifier("deck-notes")
            if !slide.notes.isEmpty {
                Text(verbatim: slide.notes).font(.callout).lineLimit(5)
            }
        }
    }

    private var layerControls: some View {
        Group {
            heading("Objects")
            Text("Front to back").font(.caption).foregroundColor(.secondary)
            ForEach(Array(slide.elements.indices.reversed()), id: \.self) { index in
                let item = slide.elements[index]
                Button {
                    selection = .init(slide: page, element: index)
                    panel = .format
                } label: {
                    HStack {
                        Circle().fill(Color.slide(item.fill ?? item.stroke ?? item.color))
                            .frame(width: 11, height: 11)
                        Text(verbatim: item.text.isEmpty ? item.label : item.text)
                            .lineLimit(1)
                        Spacer()
                    }
                    .frame(minHeight: 27)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("deck-object-\(index + 1)")
            }
        }
    }

    private var layoutControls: some View {
        Group {
            heading("New Slide")
            ForEach(Deck.Layout.allCases, id: \.rawValue) { layout in
                Button {
                    commit(.insertSlide(layout))
                } label: {
                    HStack(spacing: 9) {
                        SlidePreview(deck: deck, slide: deck.slide(layout: layout), thumbnail: CGSize(width: 78, height: 46))
                            .overlay { Rectangle().stroke(Color.secondary.opacity(0.35)) }
                        Text(verbatim: layout.rawValue).font(.subheadline).multilineTextAlignment(.leading)
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("deck-layout-\(layout)")
            }
        }
    }

    private var insertControls: some View {
        let original = deck
        let target = focus
        return Group {
            heading("Insert")
            ForEach([SlideElement.Kind.text, .rectangle, .ellipse, .line], id: \.rawValue) { kind in
                Button(kind == .text ? "Text Box" : kind.rawValue.capitalized) {
                    insert(kind)
                }
                .accessibilityIdentifier("deck-insert-\(kind.rawValue)")
            }
            Divider()
            OfficeImportButton(label: "Choose Image…", format: .image) { bytes in
                do {
                    let picture = try original.picture(bytes)
                    commit(.insert(picture), original: original, at: target)
                } catch { issue = error.localizedDescription }
            }
            Text("PNG or JPEG up to 4 MiB. Pictures are saved in the Resources folder.")
                .font(.caption).foregroundColor(.secondary)
        }
    }

    private func insert(_ kind: SlideElement.Kind) {
        let background = slide.background
        let brightness = Int(background >> 16) * 3 + Int(background >> 8 & 255) * 6 + Int(background & 255)
        let ink: UInt32 = brightness < 1350 ? 0xFFFFFF : 0x112348
        let accent: UInt32 = brightness < 1350 ? 0xFFAE73 : 0x3757BB
        let scale = min(deck.width / 960, deck.height / 540)
        let w = (kind == .text ? 400.0 : 240.0) * scale
        let h = (kind == .text ? 96.0 : kind == .line ? 0.0 : 144.0) * scale
        let shape = kind == .rectangle || kind == .ellipse
        let item = SlideElement(kind: kind, x: (deck.width - w) / 2, y: (deck.height - h) / 2,
                                width: w, height: h, text: kind == .text ? "Your text" : "",
                                fontSize: max(1, 32 * scale), alignment: .center,
                                color: shape ? background : ink, fill: shape ? accent : nil,
                                stroke: kind == .line ? ink : nil, strokeWidth: max(1, 3 * scale))
        commit(.insert(item))
    }

    private func writing(_ current: Draft) -> some View {
        Group {
            heading(current.at.element == nil ? "Speaker Notes" : "Text", close: false)
            TextEditor(text: Binding(get: { draft?.text ?? "" }, set: { draft?.text = $0 }))
                .frame(height: 142).padding(5)
                .overlay {
                    RoundedRectangle(cornerRadius: 5).stroke(Color.secondary.opacity(0.5))
                        .allowsHitTesting(false)
                }
                .accessibilityIdentifier("deck-text-input")
            HStack {
                Button("Cancel") { draft = nil; issue = nil }
                    .accessibilityIdentifier("deck-text-cancel")
                Spacer()
                Button("Apply") { applyDraft() }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("deck-text-apply")
            }
            if current.deck != deck {
                Text("Slides changed while you were typing. Copy your text before canceling.")
                    .font(.callout).foregroundColor(.orange)
            }
        }
    }

    private func applyDraft() {
        guard let current = draft else { return }
        let action: Deck.Edit
        if let i = current.at.element {
            var element = current.deck.slides[current.at.slide].elements[i]
            element.replaceText(current.text)
            action = .replace(element)
        } else { action = .notes(current.text) }
        commit(action, original: current.deck, at: current.at)
    }
}

extension SlideElement {
    var label: String {
        switch kind {
        case .text: "Text Box"
        case .image: "Picture"
        default: kind.rawValue.capitalized
        }
    }
}
#endif
