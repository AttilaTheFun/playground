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
        let position = try page.evaluate("""
            (() => {
                const target = \(target);
                target.scrollIntoView({block:'nearest'});
                const r = target.getBoundingClientRect();
                const frame = target.ownerDocument.defaultView.frameElement?.getBoundingClientRect();
                return [(frame?.x ?? 0) + r.x + r.width/2, (frame?.y ?? 0) + r.y + r.height/2];
            })()
            """)
        let xy = try #require(position as? [Double])
        for type in ["mousePressed", "mouseReleased"] {
            try page.send("Input.dispatchMouseEvent", [
                "type": type, "button": "left", "clickCount": 1, "x": xy[0], "y": xy[1],
            ])
        }
    }
}
