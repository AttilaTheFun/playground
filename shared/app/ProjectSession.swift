import Foundation
import Isomer
import Observation

/// Older projects can have a chat.json. The transcript is read-only and
/// never sent to an editor agent or rewritten when the source changes.
struct ChatMessage: Identifiable {
    enum Role: String { case user, assistant, tool }
    var id: String
    var role: Role
    var text: String
    var activities: [String]
    var toolName: String?

    init?(json: JSONValue) {
        guard let name = json["role"].string, let role = Role(rawValue: name) else { return nil }
        self.role = role
        id = json["id"].string ?? UUID().uuidString
        text = json["text"].string ?? ""
        toolName = json["toolName"].string
        activities = (json["toolCalls"].array ?? []).compactMap { call in
            guard let name = call["name"].string else { return nil }
            return Self.activityLabel(name, arguments: call["arguments"])
        }
    }

    private static func activityLabel(_ name: String, arguments: JSONValue) -> String {
        switch name {
        case "write_file": return "Writing App.swift"
        case "read_file": return "Reading App.swift"
        case "build": return "Building"
        case "run": return "Running"
        case "logs": return "Reading the logs"
        case "close_run": return "Closing the app"
        case "ui_tree": return "Reading the view tree"
        case "tap": return "Tapping \(arguments["target"].string ?? "")"
        case "type_text": return "Typing"
        case "submit": return "Pressing Return"
        case "swipe": return "Swiping"
        default: return name
        }
    }
}

@Observable
final class ProjectSession {
    let projectID: String
    let store: WebProjectStore
    let messages: [ChatMessage]
    private(set) var source: String

    init(projectID: String, store: WebProjectStore) {
        self.projectID = projectID
        self.store = store
        messages = store.loadChat(projectID)
        source = store.source(projectID)
    }

    func invalidate() {
        source = store.source(projectID)
    }
}
