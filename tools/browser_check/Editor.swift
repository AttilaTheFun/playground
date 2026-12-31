import Foundation
import Testing

struct Editor {
    let page: Chrome
    var document = "document"

    func wait(_ expression: String, for step: String, timeout: TimeInterval = 15) throws {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if try page.evaluate("Boolean(\(expression))") as? Bool == true { return }
            Thread.sleep(forTimeInterval: 0.05)
        } while Date() < deadline
        throw Failure("Editor timed out during \(step)")
    }

    func click(_ selector: String, text: String? = nil) throws {
        let match = text.map { " && e.textContent.trim() === '\($0)'" } ?? ""
        let target = "Array.from(\(document)?.querySelectorAll('\(selector)') ?? []).find(e => e.getClientRects().length\(match))"
        try wait(target, for: text ?? selector)
        // During a rotation the editor and the game can draw their new
        // layouts on different frames. Check the hit in both documents
        // and wait for the position to settle before the single click.
        let sample = """
            (() => {
                const target = \(target);
                if (!target) return null;
                target.scrollIntoView({block:'nearest'});
                const r = target.getBoundingClientRect();
                const doc = target.ownerDocument, frame = doc.defaultView.frameElement;
                const x = r.x + r.width/2, y = r.y + r.height/2;
                if (!frame) return [x, y];
                const box = frame.getBoundingClientRect();
                if (document.elementFromPoint(box.x+x, box.y+y) !== frame ||
                    !target.contains(doc.elementFromPoint(x, y))) return null;
                return [box.x + x, box.y + y];
            })()
            """
        let deadline = Date().addingTimeInterval(15)
        var previous: [Double]?
        var xy = [Double]()
        repeat {
            let next = try page.evaluate(sample) as? [Double]
            if let next, document == "document" || previous == next {
                xy = next
                break
            }
            previous = next
            Thread.sleep(forTimeInterval: 0.05)
        } while Date() < deadline
        guard xy.count == 2 else { throw Failure("Could not hit \(text ?? selector) in the visible editor") }
        for type in ["mousePressed", "mouseReleased"] {
            try page.send("Input.dispatchMouseEvent", [
                "type": type, "button": "left", "clickCount": 1, "x": xy[0], "y": xy[1],
            ])
        }
    }
}
