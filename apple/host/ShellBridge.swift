// Linked once in PlaygroundServices. Pass only values and actions across
// the boundary between the two SwiftUI and Observation implementations.
import Foundation

@MainActor
public enum ShellBridge {
    public static var newProject: (() -> Void)?
    public static var run: (() -> Void)?
    public static var availabilityChanged: ((Bool, Bool) -> Void)?
    public static var presentRun: (() -> Void)?
    public static var presentWeb: ((URL, String) -> Void)?
}
