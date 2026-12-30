import ArgumentParser
import Foundation
import ShakerMCP

#if !SWIFT_PACKAGE
  import FTLS
  import WasmKit
  #if os(Linux)
    import Glibc
  #endif

  /// The input is Swift, never externally supplied Wasm. Only standalone,
  /// metered scalar modules may reach this game interpreter.
  private struct Game {
    let source: String
    let size: Int
    let step: WasmKit.Function
    let draw: WasmKit.Function

    init(source: String, wasm: [UInt8]) throws {
      self.source = source
      size = wasm.count
      try GameFrame.checkModule(wasm)
      let module = try parseWasm(bytes: wasm)
      guard module.imports.isEmpty else { throw ValidationError("Guest imports disabled.") }
      let instance = try module.instantiate(store: Store(engine: Engine()), imports: Imports())
      func function(_ name: String, _ inputs: Int, _ outputs: Int) throws -> WasmKit.Function {
        guard let fn = instance.exports[function: name],
          fn.type.parameters == Array(repeating: .f32, count: inputs),
          fn.type.results == Array(repeating: .f32, count: outputs)
        else { throw ValidationError("Missing or incompatible \(name) function.") }
        return fn
      }
      guard try function("shakerV1", 0, 1).invoke() == [.f32(Float(1).bitPattern)] else {
        throw ValidationError("Incompatible player version.")
      }
      step = try function("step", 11, 8)
      draw = try function("draw", 9, 8)
    }

    func call(_ fn: WasmKit.Function, _ input: [Float]) throws -> [Float] {
      do {
        return try fn.invoke(input.map { .f32($0.bitPattern) }).map { Float(bitPattern: $0.f32) }
      } catch {
        throw ValidationError("Swift trapped or exceeded its work limit (512 steps per call).")
      }
    }
  }

  private final class EngineSession {
    var compiler = Compiler(
      configuration: Configuration(wasmFuel: 512, wasmFuelPerCall: true),
      plugins: [WasmEntryPoint("shakerV1", parameters: [], result: .float)]
    ).makeSession()
    var current: Game?

    func handle(_ request: GameRequest) throws -> GameFrame {
      guard request.source.utf8.count <= 65536, (0...120).contains(request.frames),
        (0...360).contains(request.x ?? 0)
      else { throw ValidationError("Invalid game request.") }
      try GameFrame.checkState(request.state)
      var elapsed = 0.0
      var reused = 0
      let game: Game
      if let current, current.source.utf8.elementsEqual(request.source.utf8) {
        game = current
      } else {
        let start = ProcessInfo.processInfo.systemUptime
        compiler.update(SourceFile(name: "Input.swift", source: request.source))
        let result = try compiler.compile(to: .wasm)
        elapsed = (ProcessInfo.processInfo.systemUptime - start) * 1000
        reused = result.metrics.functionsReused
        game = try Game(source: request.source, wasm: result.bytes)
      }
      var state = request.state
      func advance(_ dt: Float, _ down: Float) throws {
        state = try game.call(game.step, state + [dt, request.x ?? 0, down])
        try GameFrame.checkState(state)
      }
      if request.start || request.frames == 0 {
        try advance(0, request.start ? 2 : 0)
      }
      for _ in 0..<request.frames {
        try advance(1 / 60, request.x == nil ? 0 : 1)
      }
      var marks: [[Float]] = []
      for index in 0...512 {
        let mark = try game.call(game.draw, state + [Float(index)])
        if mark[0] == 0 {
          let frame = try GameFrame(
            state: state, marks: marks, compileMS: elapsed,
            reusedFunctions: reused, wasmBytes: game.size)
          current = game
          return frame
        }
        marks.append(mark)
      }
      throw ValidationError("Too many drawing commands.")
    }
  }
#endif

struct GameWorker: ParsableCommand {
  static let configuration = CommandConfiguration(commandName: "game-worker", shouldDisplay: false)
  #if !SWIFT_PACKAGE
    static let available = true
    func run() throws {
      #if os(Linux)
        // Limit compiler allocations too. Preserve a tighter inherited cap.
        let resource = Int32(RLIMIT_AS.rawValue)
        var limits = rlimit()
        guard getrlimit(resource, &limits) == 0 else {
          throw ValidationError("Cannot read memory limit.")
        }
        limits.rlim_cur = min(limits.rlim_cur, 512 * 1024 * 1024)
        guard setrlimit(resource, &limits) == 0 else {
          throw ValidationError("Cannot limit worker memory.")
        }
      #endif
      let session = EngineSession()
      let screens = ScreenSession()
      while let line = readLine() {
        let reply: GameReply
        do {
          let request = try JSONDecoder().decode(GameRequest.self, from: Data(line.utf8))
          if let input = request.screen {
            reply = .screen(try screens.handle(request.source, input: input))
          } else {
            reply = .frame(try session.handle(request))
          }
        } catch {
          reply = .failure(String(String(describing: error).prefix(2048)))
        }
        try FileHandle.standardOutput.write(contentsOf: JSONEncoder().encode(reply) + Data([10]))
      }
    }
  #else
    static let available = false
    func run() throws { throw ValidationError("Build the Shaker CLI with Bazel to enable FTLS.") }
  #endif
}

#if !SWIFT_PACKAGE
  /// Called only for a worker child before the desktop app initializes.
  public func runShakerPreviewWorker() throws {
    try GameWorker().run()
  }
#endif
