#if !SWIFT_PACKAGE && (os(macOS) || os(Linux))
import ArgumentParser
import Foundation
import FTLS
import ShakerMCP
import WasmKit

/// Scalar Swift only. Each compilation uses the same FTLS entry-point
/// check and metering as the game worker, without its drawing contract.
public func runShakerLiveFunctionWorker() throws {
    var engine: LiveFunctionEngine?
    while let line = readLine() {
        let reply: LiveFunction.Reply
        do {
            let request = try JSONDecoder().decode(LiveFunction.Request.self, from: Data(line.utf8))
            switch request {
            case .compile(let name, let source):
                guard (1...64).contains(name.utf8.count), source.utf8.count <= 65_536 else {
                    throw ValidationError("Invalid live function request.")
                }
                let compiler = engine.flatMap { $0.name == name ? $0 : nil } ?? LiveFunctionEngine(name)
                engine = compiler
                reply = .ready(compileMS: try compiler.install(source))
            case .call(let input):
                guard let engine else { throw ValidationError("Compile the live function first.") }
                reply = .value(try engine.call(input))
            }
        } catch {
            reply = .failure(String(String(describing: error).prefix(1_024)))
        }
        try FileHandle.standardOutput.write(contentsOf: JSONEncoder().encode(reply) + [10])
    }
}

private final class LiveFunctionEngine {
    let name: String
    private var function: WasmKit.Function?
    private var compiler: CompilationSession

    init(_ name: String) {
        self.name = name
        compiler = Compiler(
            configuration: Configuration(wasmFuel: 512, wasmFuelPerCall: true),
            plugins: [WasmEntryPoint(name, parameters: [.float, .float, .float, .float], result: .float)]
        ).makeSession()
    }

    func install(_ source: String) throws -> Double {
        let start = ProcessInfo.processInfo.systemUptime
        compiler.update(SourceFile(name: "Input.swift", source: source))
        let bytes = try compiler.compile(to: .wasm).bytes
        let elapsed = (ProcessInfo.processInfo.systemUptime - start) * 1000
        try GameFrame.checkModule(bytes)
        let module = try parseWasm(bytes: bytes)
        guard module.imports.isEmpty else { throw ValidationError("Guest imports disabled.") }
        let instance = try module.instantiate(store: Store(engine: Engine()), imports: Imports())
        guard let entry = instance.exports[function: name],
              entry.type.parameters == [.f32, .f32, .f32, .f32],
              entry.type.results == [.f32] else {
            throw ValidationError("Expected \(name)(Float, Float, Float, Float) -> Float.")
        }
        function = entry
        return elapsed
    }

    func call(_ input: SIMD4<Float>) throws -> Float {
        guard let function else { throw ValidationError("No live function is installed.") }
        let values: [WasmKit.Value]
        do {
            values = try function.invoke((0..<4).map { .f32(input[$0].bitPattern) })
        } catch {
            throw ValidationError("\(name) trapped or exceeded 512 steps.")
        }
        guard let bits = values.first?.f32, Float(bitPattern: bits).isFinite else {
            throw ValidationError("\(name) returned a non-finite value.")
        }
        return Float(bitPattern: bits)
    }
}
#endif
