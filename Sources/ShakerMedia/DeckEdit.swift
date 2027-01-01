import Foundation

public extension Deck {
    /// A position in a particular deck revision. The editor keeps this out
    /// of the source document, alongside any unfinished text or drag.
    struct Selection: Equatable, Sendable {
        public var slide: Int
        public var element: Int?

        public init(slide: Int = 0, element: Int? = nil) {
            self.slide = slide
            self.element = element
        }

        public func clamped(to deck: Deck) -> Selection {
            guard deck.slides.indices.contains(slide) else {
                return Selection(slide: max(0, min(slide, deck.slides.count - 1)))
            }
            if let element, !deck.slides[slide].elements.indices.contains(element) {
                return Selection(slide: slide)
            }
            return self
        }
    }

    enum Edit: Sendable {
        case insertSlide(Layout), duplicateSlide, deleteSlide, moveSlide(to: Int)
        case replaceSlides(Deck), insertSlides(Deck)
        case background(UInt32), notes(String)
        case insert(SlideElement), replace(SlideElement), duplicate, delete, move(to: Int)
    }

    /// Return the new value and selection together. No partial edit is
    /// published when an insertion exceeds the budget or the selection
    /// belongs to a slide that no longer exists.
    func applying(_ edit: Edit, at selection: Selection) throws -> (deck: Deck, selection: Selection) {
        let page = selection.slide
        guard slides.indices.contains(page), selection.clamped(to: self) == selection else {
            throw DeckFailure.selection
        }
        var next = self
        var focus = selection
        switch edit {
        case .insertSlide(let layout):
            next.slides.insert(slide(layout: layout), at: page + 1)
            focus = Selection(slide: page + 1)
        case .duplicateSlide:
            next.slides.insert(slides[page], at: page + 1)
            focus = Selection(slide: page + 1)
        case .deleteSlide:
            guard slides.count > 1 else { throw DeckFailure.slideCount }
            next.slides.remove(at: page)
            focus = Selection(slide: min(page, next.slides.count - 1))
        case .moveSlide(let index):
            guard slides.indices.contains(index) else { throw DeckFailure.selection }
            next.slides.remove(at: page)
            next.slides.insert(slides[page], at: index)
            focus.slide = index
        case .replaceSlides(let source):
            next = source
            focus = Selection()
        case .insertSlides(let source):
            try source.validate()
            guard slides.count + source.slides.count <= Self.slideLimit else { throw DeckFailure.slideCount }
            let inserted = source.slides.map { fit($0, fromWidth: source.width, height: source.height) }
            next.slides.insert(contentsOf: inserted, at: page + 1)
            for warning in source.warnings where !next.warnings.contains(warning) {
                next.warnings.append(warning)
            }
            focus = Selection(slide: page + 1)
        case .background(let color):
            next.slides[page].background = color
        case .notes(let text):
            next.slides[page].notes = text
        case .insert(let object):
            focus.element = slides[page].elements.count
            next.slides[page].elements.append(object)
        case .replace(let object):
            guard let index = focus.element else { throw DeckFailure.selection }
            next.slides[page].elements[index] = object
        case .duplicate:
            guard let index = focus.element else { throw DeckFailure.selection }
            var copy = slides[page].elements[index]
            let offset = min(20, min(width, height) * 0.04)
            copy.x += copy.x + offset < width ? offset : -offset
            copy.y += copy.y + offset < height ? offset : -offset
            next.slides[page].elements.insert(copy, at: index + 1)
            focus.element = index + 1
        case .delete:
            guard let index = focus.element else { throw DeckFailure.selection }
            next.slides[page].elements.remove(at: index)
            focus.element = nil
        case .move(let target):
            guard let index = focus.element, slides[page].elements.indices.contains(target) else {
                throw DeckFailure.selection
            }
            next.slides[page].elements.remove(at: index)
            next.slides[page].elements.insert(slides[page].elements[index], at: target)
            focus.element = target
        }
        try next.validate()
        return (next, focus)
    }

    /// Preserve the aspect ratio and center content when inserting a
    /// presentation with a different paper size.
    internal func fit(_ slide: Slide, fromWidth w: Double, height h: Double) -> Slide {
        if w == width && h == height { return slide }
        let scale = min(width / w, height / h)
        let dx = (width - w * scale) / 2
        let dy = (height - h * scale) / 2
        var result = slide
        for i in result.elements.indices {
            result.elements[i].x = dx + slide.elements[i].x * scale
            result.elements[i].y = dy + slide.elements[i].y * scale
            result.elements[i].width *= scale
            result.elements[i].height *= scale
            result.elements[i].fontSize = max(1, slide.elements[i].fontSize * scale)
            for j in result.elements[i].runs.indices {
                if let size = slide.elements[i].runs[j].size {
                    result.elements[i].runs[j].size = max(1, size * scale)
                }
            }
            result.elements[i].strokeWidth *= scale
        }
        return result
    }

    func picture(_ bytes: Data) throws -> SlideElement {
        let size = try SlideElement.imageSize(bytes)
        let scale = min(width * 0.7 / Double(size.width), height * 0.7 / Double(size.height))
        let w = Double(size.width) * scale
        let h = Double(size.height) * scale
        return SlideElement(kind: .image, x: (width - w) / 2, y: (height - h) / 2,
                            width: w, height: h, image: bytes)
    }
}
