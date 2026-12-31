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

    private func find(_ name: String, row: Bool = false, menu: Bool = false,
                      source: String? = nil) throws -> AXUIElement {
        func match(_ element: AXUIElement, _ enclosing: AXUIElement?, _ depth: Int) -> AXUIElement? {
            guard depth < (menu ? 7 : 36) else { return nil }
            let role = value(element, "AXRole") as? String
            if role == "AXTextArea" {
                guard let source, value(element, "AXValue") as? String == source else { return nil }
                return element
            }
            let item = role == "AXRow" ? element : enclosing
            if row, let item {
                for attribute in ["AXTitle", "AXDescription", "AXValue"] {
                    if let label = value(element, attribute) as? String,
                       label == name || label.hasPrefix(name + ",") { return item }
                }
            } else if menu, role == "AXMenuItem", value(element, "AXTitle") as? String == name,
                      value(element, "AXEnabled") as? Bool != false {
                return element
            } else if source == nil, !row, !menu, value(element, "AXIdentifier") as? String == name,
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
            if menu {
                if let bar = value(app, "AXMenuBar"), CFGetTypeID(bar) == AXUIElementGetTypeID(),
                   let found = match(bar as! AXUIElement, nil, 0) { return found }
            } else {
                for window in value(app, "AXWindows") as? [AXUIElement] ?? [] {
                    if let found = match(window, nil, 0) { return found }
                }
            }
            Thread.sleep(forTimeInterval: 0.15)
        } while Date() < deadline
        throw Failure("The test editor did not expose \(name) to Accessibility")
    }

    func waitFor(_ id: String) throws {
        _ = try find(id)
    }

    func press(_ id: String, menu: Bool = false) throws {
        let answer = AXUIElementPerformAction(try find(id, menu: menu), "AXPress" as CFString)
        guard answer == .success else { throw Failure("Press \(id) failed (AX \(answer.rawValue))") }
    }

    func select(_ name: String, source: String) throws {
        let row = try find(name, row: true)
        let answer = AXUIElementSetAttributeValue(row, "AXSelected" as CFString, kCFBooleanTrue)
        guard answer == .success || AXUIElementPerformAction(row, "AXPress" as CFString) == .success
        else { throw Failure("Select \(name) failed (AX \(answer.rawValue))") }
        // A legacy project selects its App.swift child once open. Verify
        // the actual source, not the transient parent-row highlight.
        _ = try find(name + "/App.swift", source: source)
    }

    func verifyRunWindow(_ title: String) throws {
        let deadline = Date().addingTimeInterval(5)
        repeat {
            let windows = value(app, "AXWindows") as? [AXUIElement] ?? []
            if windows.count >= 2, windows.contains(where: {
                value($0, "AXTitle") as? String == title && value($0, "AXMinimized") as? Bool != true
            }) { return }
            Thread.sleep(forTimeInterval: 0.1)
        } while Date() < deadline
        throw Failure("Expected a separate Run window for \(title)")
    }
}
#endif
