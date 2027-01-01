import Foundation

struct Editor {
    let page: Chrome
    var document = "document"

    func wait(_ expression: String, for step: String, timeout: TimeInterval = 15) throws {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if try page.evaluate("Boolean(\(expression))") as? Bool == true { return }
            Thread.sleep(forTimeInterval: 0.05)
        } while Date() < deadline
        let visible = try page.evaluate("document.body?.innerText.slice(-640)") as? String ?? ""
        throw Failure("Editor timed out during \(step). Visible content was \(visible)")
    }

    func click(_ selector: String, text: String? = nil, timeout: TimeInterval = 15) throws {
        let match = try text.map { " && e.innerText?.trim() === \(try literal($0))" } ?? ""
        let target = "Array.from(\(document)?.querySelectorAll(\(try literal(selector))) ?? []).find(e => e.getClientRects().length\(match))"
        try wait(target, for: text ?? selector, timeout: timeout)
        // During a rotation the editor and the game can draw their new
        // layouts on different frames. Check the hit in both documents
        // and wait for the position to settle before the single click.
        let sample = """
            (() => {
                const target = \(target);
                if (!target || target.closest('[disabled],[aria-disabled="true"]')) return null;
                target.scrollIntoView({block:'nearest',inline:'nearest'});
                const r = target.getBoundingClientRect();
                const doc = target.ownerDocument, frame = doc.defaultView.frameElement;
                const x = r.x + r.width/2, y = r.y + r.height/2;
                if (!frame) {
                    const hit = doc.elementFromPoint(x,y);
                    return hit && (target.contains(hit) || hit.contains(target)) ? [x,y] : null;
                }
                const box = frame.getBoundingClientRect();
                if (document.elementFromPoint(box.x+x, box.y+y) !== frame ||
                    !target.contains(doc.elementFromPoint(x, y))) return null;
                return [box.x + x, box.y + y];
            })()
            """
        let deadline = Date().addingTimeInterval(timeout)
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

    func literal<T: Encodable>(_ value: T) throws -> String {
        String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
    }
}
