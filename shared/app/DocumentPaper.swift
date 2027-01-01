#if canImport(ShakerEditor) && canImport(ShakerMedia)
import Foundation
import ShakerMedia
import SwiftUI

/// The selection follows the source paragraph, not a movable text box.
/// Preserve the page geometry while drawing its selection on a separate layer.
struct DocumentPaper: View {
    let model: ShakerMedia.Document
    let pages: [ShakerMedia.Document.Page]
    let index: Int
    let selected: DocumentPosition?
    let input: DocumentEditor.PaperInput?
    let select: (DocumentPosition, Bool) -> Void
    @State private var lastTap: Tap?

    private struct Tap {
        let position: DocumentPosition
        let time: Date
        let location: CGPoint
    }

    var page: ShakerMedia.Document.Page { pages[index] }

    var body: some View {
        GeometryReader { proxy in
            let scale = min(proxy.size.width / CGFloat(model.width), proxy.size.height / CGFloat(model.height))
            let sheet = CGSize(width: CGFloat(model.width) * scale, height: CGFloat(model.height) * scale)
            ZStack(alignment: .topLeading) {
                SlidePreview(deck: Deck(width: model.width, height: model.height), slide: page.slide)
                    .frame(width: sheet.width, height: sheet.height)
                    .contentShape(Rectangle())
                    .gesture(taps(scale))
                    .allowsHitTesting(input == nil)
                if let selected, let frame = bounds(selected) {
                    let box = CGRect(x: frame.minX * scale, y: frame.minY * scale,
                                     width: frame.width * scale, height: frame.height * scale)
                    if let input {
                        let first = page.blockIndices.firstIndex(of: selected.block) ?? 0
                        DocumentInlineField(input: input, box: box, sheet: sheet,
                                            fontSize: CGFloat(page.slide.elements[first].fontSize) * scale)
                    } else {
                        RoundedRectangle(cornerRadius: 2)
                            .stroke(Color.accentColor.opacity(0.85), lineWidth: 1.5)
                            .frame(width: box.width + 4, height: box.height + 4)
                            .position(x: box.midX, y: box.midY)
                            .allowsHitTesting(false)
                    }
                }
            }
            .frame(width: sheet.width, height: sheet.height)
            .accessibilityIdentifier("document-preview")
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
    }

    private func taps(_ scale: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0).onEnded { event in
            guard selected != nil, scale > 0, abs(event.translation.width) < 8,
                  abs(event.translation.height) < 8 else { return }
            let x = Double(event.location.x / scale), y = Double(event.location.y / scale)
            for i in page.slide.elements.indices.reversed() {
                let box = page.slide.elements[i]
                if x >= box.x, x <= box.x + box.width, y >= box.y, y <= box.y + box.height {
                    let at = position(for: i)
                    let now = Date()
                    if let lastTap, lastTap.position == at, now.timeIntervalSince(lastTap.time) < 0.5,
                       abs(event.location.x - lastTap.location.x) < 12, abs(event.location.y - lastTap.location.y) < 12 {
                        self.lastTap = nil
                        select(at, true)
                    } else {
                        lastTap = Tap(position: at, time: now, location: event.location)
                        select(at, false)
                    }
                    return
                }
            }
            lastTap = nil
        }
    }

    private func position(for element: Int) -> DocumentPosition {
        .target(in: model, pages: pages, page: index, element: element)
    }

    private func bounds(_ position: DocumentPosition) -> CGRect? {
        guard model.blocks.indices.contains(position.block) else { return nil }
        var frame = CGRect.null
        var skip: Int?
        if case .table(let table) = model.blocks[position.block],
           let count = table.rows.first?.count, let first = page.blockIndices.firstIndex(of: position.block) {
            let start = self.position(for: first)
            skip = (position.row - start.row) * count + position.column - start.column
        }
        for i in page.blockIndices.indices where page.blockIndices[i] == position.block {
            let box = page.slide.elements[i]
            if let value = skip {
                guard box.kind == .rectangle else { continue }
                skip = value - 1
                guard value == 0 else { continue }
            }
            frame = frame.union(CGRect(x: box.x, y: box.y, width: box.width, height: box.height))
        }
        return frame.isNull ? nil : frame
    }
}
#endif
