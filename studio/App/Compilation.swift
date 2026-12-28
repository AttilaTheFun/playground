import Foundation
import ShakerLive
import ShakerScene

#if os(WASI)
    import IsomerFFI

    @ExportedEnum
    public enum StudioKey: String { case profiles }

    @ExportedInterface(namespace: "shaker")
    public protocol ProfileService {
        func sample(payload: String) async throws -> String
        func available() -> Bool
        func supportsMetal() -> Bool
    }

    private nonisolated(unsafe) let profiles: (any ProfileService)? = {
        (dependencies[StudioKey.profiles] as? () -> any ProfileService)?()
            ?? dependencies[StudioKey.profiles] as? any ProfileService
    }()
#endif

private struct Payload: Encodable {
    let source: String
    let rings: Int
    let base: Float
    let neck: Float
    let bulge: Float
}

private struct Diagnostic: Error, CustomStringConvertible {
    let description: String
}

private func evaluate(_ request: RadiusRequest) async throws -> [Float] {
    #if os(WASI)
        if let profiles, profiles.available() {
            let payload = Payload(
                source: request.source, rings: request.rings, base: request.base, neck: request.neck,
                bulge: request.bulge)
            let json = String(decoding: try JSONEncoder().encode(payload), as: UTF8.self)
            let result = try await profiles.sample(payload: json)
            if result.hasPrefix("!") { throw Diagnostic(description: String(result.dropFirst())) }
            return try JSONDecoder().decode([Float].self, from: Data(result.utf8))
        }
    #endif
    guard request.source == LiveVase.defaultSource else {
        throw Diagnostic(description: "This build has no Swift compiler.")
    }
    return request.evaluate(Vase.radiusV1)
}

extension Session {
    var hasGPU: Bool {
        #if os(WASI)
            return profiles?.supportsMetal() ?? false
        #else
            return true
        #endif
    }

    var hasCompiler: Bool {
        #if os(WASI)
            return profiles?.available() == true
        #else
            return false
        #endif
    }

    func compile(_ code: String? = nil, record: Bool = false) {
        guard case .vase = scene.node(at: live.path)?.geometry else { return }
        compileTask?.cancel()
        do {
            let request = try live.request(editor, source: code)
            compileTask = Task { [weak self] in
                do {
                    let values = try await evaluate(request)
                    guard !Task.isCancelled, let self else { return }
                    var next = self.live
                    guard try next.publish(request, samples: values, in: self.editor) else { return }
                    if record {
                        try self.editor.apply([.source(file: "Radius.swift", swift: request.source)])
                    }
                    self.live = next
                    self.status =
                        "Profile " + String(next.active?.generation ?? 0) + "  ·  r(0.5) "
                        + number(values[request.rings / 2], decimals: 4) + " m"
                    self.clearSimulation()
                    try self.refresh()
                } catch {
                    guard !Task.isCancelled, let self else { return }
                    self.live.reject(request, in: self.editor, diagnostic: String(describing: error))
                }
            }
        } catch { failure = String(describing: error) }
    }

    func applySource() {
        if elapsed > 0 { seek(0) }
        compile(source, record: true)
    }

    func syncCodeHistory(previous: String?) {
        let code = editor.document.sources["Radius.swift"] ?? LiveVase.defaultSource
        if previous != code {
            source = code
            compile(code)
        } else if live.active != nil {
            compile()
        }
    }
}
