#if os(WASI)
import IsomerFFI
import Foundation

@ExportedEnum
public enum BrowserKey: String { case viewport }

@ExportedInterface(namespace: "shaker")
public protocol ViewportService {
    func events() -> String
    func readLocal(key: String) -> String
    func writeLocal(key: String, text: String) -> Bool
    func localConflict() -> Bool
    func saveSession(text: String, name: String) -> Bool
    func chooseReplay() -> Bool
    func copyReplay(fragment: String) -> Bool
    func replayEvent() -> String
    func discardReplay() -> Bool
    func captureVideo(sound: Bool) -> Bool
    func finishVideo(keep: Bool) -> Bool
    func saveVideo(name: String) -> Bool
    func submit(samples: String, rate: Double, lead: Double, limit: Double) -> Bool
    func previewEvent() -> String
    func isProjectRun() -> Bool
    func isEditorPreview() -> Bool
    func reportEditor(token: String, text: String) -> Bool
    func traceEdits() -> Bool
    func markEdit(stage: String, detail: String) -> Bool
    func sourceCatalog() -> String
    func requestSources() -> Bool
    func buildFunction(source: String, name: String, token: String) -> Bool
    func useFunction(token: String) -> Bool
    func evaluateFunction(token: String, a: Double, b: Double, c: Double, d: Double) -> Double
    func linkFragment() -> String
    func copyFragment(fragment: String) -> String
    func canOpenShaker() -> Bool
    func openShaker(fragment: String) -> Bool
    func downloadPackage(value: String, name: String) -> Bool
    func canLinkFile() -> Bool
    func fileAction(action: String, name: String, token: String) -> Bool
}

nonisolated(unsafe) let platformView: (any ViewportService)? = {
    (dependencies[BrowserKey.viewport] as? () -> any ViewportService)?()
        ?? dependencies[BrowserKey.viewport] as? any ViewportService
}()

extension OrbitLens {
    func pollWebDevices() {
        guard let events = platformView?.events(), !events.isEmpty else { return }
        for line in events.split(separator: "\n") {
            let value = line.dropFirst()
            switch line.first {
            case "+": controls.key(String(value), down: true)
            case "-": controls.key(String(value), down: false)
            case "@":
                let parts = value.split(separator: ",")
                guard parts.count == 5, let x = Float(parts[0]), let y = Float(parts[1]),
                      let u = Float(parts[2]), let v = Float(parts[3]),
                      let buttons = UInt32(parts[4]) else { continue }
                controls.gamepad(left: [x, y], right: [u, v], buttons: buttons)
            case "%": film.captureEnded(ok: value == "ready")
            case ":": break
            default:
                // SwiftUI resets the canceled drag. Only the secondary
                // mouse button is handled outside the gesture system.
                if line == "cancel" { controls.release(.secondary) }
                else if line == "blur" || line == "unfocus" { controls.loseFocus() }
                else { controls.releaseAll() }
                if line == "blur", stage == .exploring { transition(.paused) }
            }
        }
    }
}
#endif
