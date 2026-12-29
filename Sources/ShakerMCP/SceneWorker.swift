import Foundation
import ShakerAutomation
import ShakerDocument
import ShakerGLTF
import ShakerOffline

/// The synchronous parts of mesh generation and GLB encoding do not observe
/// Swift task cancellation. Terminate the child to actually stop that work.
public struct SceneWorker: Sendable {
  let executable: URL
  let timeout: TimeInterval

  func run(_ bytes: Data, focus: String?, export: Bool) throws -> Data {
    var arguments = ["mcp-preview"]
    if export { arguments.append("--export") }
    if let focus {
      guard focus.utf8.count <= 4096, !focus.contains("\0") else {
        throw ToolError("Invalid focus path.")
      }
      arguments.append("--focus=" + focus)
    }
    let input = Pipe()
    let output = Pipe()
    let action = export ? "GLB export" : "Render"
    let expired = ToolError("\(action) timed out. Simplify the scene or use the CLI directly.")
    guard timeout > 0 else { throw expired }
    let process = try PreviewProcess(executable, arguments, input: input, output: output)
    let expires = DispatchTime.now() + timeout
    let deadline = DispatchWorkItem { process.stop() }
    DispatchQueue.global().asyncAfter(deadline: expires, execute: deadline)
    defer { deadline.cancel() }
    let writer = input.fileHandleForWriting
    // The worker consumes all input before emitting any output. EOF on a
    // timeout also unblocks the writer if the input exceeded the pipe size.
    do {
      try writer.write(contentsOf: bytes)
      try writer.close()
    } catch {
      try? writer.close()
    }
    let result = try output.fileHandleForReading.readToEnd()
    let succeeded = process.succeeded()
    // The dispatch queue may service the timer after the worker exits.
    if DispatchTime.now() >= expires {
      throw expired
    }
    guard succeeded, let result, !result.isEmpty else {
      throw ToolError("\(action) failed. Check the scene and use the CLI for large models.")
    }
    return result
  }

  public static func preview(_ bytes: Data, focus: String?, export: Bool) async throws -> Data {
    let doc = try Document.read(bytes)
    if export {
      let glb = try GLTF.binary(doc.scene, animation: doc.animation)
      guard glb.count <= 16 * AgentSession.maxRequest else {
        throw ToolError("Use shaker export for large models.")
      }
      return glb
    }
    let preview = try Preview(
      doc.scene, focus: focus,
      options: RenderOptions(width: 480, height: 320, samples: 1, workers: 2))
    return try await preview.render(angle: 0).png()
  }
}
