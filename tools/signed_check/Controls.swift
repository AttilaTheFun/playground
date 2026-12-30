#if os(macOS)
import ApplicationServices
import Foundation

/// Only our child, only through existing accessibility controls. No global
/// keystrokes, display coordinates, permission prompts or preference changes.
struct Controls {
    static var trusted: Bool { AXIsProcessTrusted() }

    private let app: AXUIElement

    init(_ process: pid_t) {
        app = AXUIElementCreateApplication(process)
        AXUIElementSetMessagingTimeout(app, 2)
    }

    private func value(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var answer: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &answer) == .success else { return nil }
        return answer
    }

    private func find(_ name: String, row: Bool = false) throws -> AXUIElement {
        func match(_ element: AXUIElement, _ enclosing: AXUIElement?, _ depth: Int) -> AXUIElement? {
            guard depth < 32 else { return nil }
            let item = value(element, "AXRole") as? String == "AXRow" ? element : enclosing
            if row, let item {
                for attribute in ["AXTitle", "AXDescription", "AXValue"] where value(element, attribute) as? String == name {
                    return item
                }
            } else if !row, value(element, "AXIdentifier") as? String == name,
                      value(element, "AXEnabled") as? Bool != false {
                return element
            }
            for child in value(element, "AXChildren") as? [AXUIElement] ?? [] {
                if let found = match(child, item, depth + 1) { return found }
            }
            return nil
        }
        let deadline = Date().addingTimeInterval(20)
        repeat {
            for window in value(app, "AXWindows") as? [AXUIElement] ?? [] {
                if let found = match(window, nil, 0) { return found }
            }
            Thread.sleep(forTimeInterval: 0.15)
        } while Date() < deadline
        throw Failure("The test editor did not expose \(name) to Accessibility")
    }

    func waitFor(_ id: String) throws {
        _ = try find(id)
    }

    func press(_ id: String) throws {
        let answer = AXUIElementPerformAction(try find(id), "AXPress" as CFString)
        guard answer == .success else { throw Failure("Press \(id) failed (AX \(answer.rawValue))") }
    }

    func select(_ name: String) throws {
        let row = try find(name, row: true)
        let answer = AXUIElementSetAttributeValue(row, "AXSelected" as CFString, kCFBooleanTrue)
        guard answer == .success else { throw Failure("Select \(name) failed (AX \(answer.rawValue))") }
        let deadline = Date().addingTimeInterval(5)
        while value(row, "AXSelected") as? Bool != true {
            guard Date() < deadline else { throw Failure("The sidebar did not select \(name)") }
            Thread.sleep(forTimeInterval: 0.1)
        }
    }
}
#endif
