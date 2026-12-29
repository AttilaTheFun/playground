#if !SWIFT_PACKAGE
  import ArgumentParser
  import FTLS
  import Foundation
  import ShakerMCP
  import WasmKit

  /// A fresh guest for every call. The validated state snapshot in the
  /// parent survives a trap or even the death of the compiler process.
  private struct ScreenGuest {
    let memory: WasmKit.Memory
    let instance: WasmKit.Instance
    var baseline: [UInt8]

    init(_ program: ScreenModule, _ state: [String: ScreenValue]) throws {
      let instance = try program.module.instantiate(
        store: Store(engine: Engine()), imports: Imports())
      guard let page = instance.exports[memory: "memory"], page.byteCount == 65536 else {
        throw ValidationError("Expected a fixed 64 KiB SwiftUI memory.")
      }
      self.instance = instance
      memory = page
      try page.withUnsafeMutableBufferPointer(offset: 0, count: 65536) { buffer in
        for (i, slot) in program.schema.slots.enumerated() {
          guard let value = state[slot.key] else { throw ValidationError("Missing SwiftUI slot.") }
          for base in [8192, 8448] {
            buffer.storeBytes(
              of: value.bits.littleEndian, toByteOffset: base + i * 8, as: UInt64.self)
          }
        }
      }
      baseline = try page.withUnsafeBufferPointer(offset: 0, count: 65536) { Array($0) }
    }

    private func call(_ name: String) throws -> (UInt32, [UInt8]) {
      guard let fn = instance.exports[function: name], fn.type.parameters.isEmpty,
        fn.type.results == [.i32]
      else { throw ValidationError("Invalid SwiftUI export.") }
      let result: UInt32
      do { result = try fn.invoke()[0].i32 } catch {
        throw ValidationError("SwiftUI trapped or exceeded its work limit.")
      }
      return (result, try memory.withUnsafeBufferPointer(offset: 0, count: 65536) { Array($0) })
    }

    func render(_ schema: ScreenSchema) throws -> ScreenPlan {
      let (size, page) = try call("ftls_plan3")
      try screenCheck((16...49152).contains(size))
      let end = 16384 + Int(size)
      try screenCheck(
        page[..<16384] == baseline[..<16384] && page[end...] == baseline[end...],
        "Unexpected SwiftUI plan write.")
      return try ScreenPlan(page[16384..<end], schema: schema)
    }

    mutating func tap(
      _ action: UInt32, schema: ScreenSchema,
      state: [String: ScreenValue]
    ) throws -> [String: ScreenValue] {
      guard let index = schema.actions.firstIndex(where: { $0.id == action }) else {
        throw ValidationError("Unknown SwiftUI action.")
      }
      let (mask, page) = try call("ftls_action3_\(index)")
      try screenCheck(mask & ~schema.actions[index].mask == 0)
      var next = state
      for (i, slot) in schema.slots.enumerated() where (mask & (1 << i)) != 0 {
        let offset = 8448 + i * 8
        let span = offset..<(offset + 8)
        var reader = ScreenReader(bytes: page[span])
        let bits = try reader.cell()
        switch slot.initial {
        case .integer where bits <= UInt32.max:
          next[slot.key] = .integer(Int32(bitPattern: UInt32(bits)))
        case .boolean where bits <= 1: next[slot.key] = .boolean(bits == 1)
        default: throw ValidationError("Invalid SwiftUI action result.")
        }
        baseline[span] = page[span]
      }
      try screenCheck(baseline == page, "Unexpected SwiftUI action write.")
      return next
    }
  }

  final class ScreenSession {
    private var compiler = Compiler.snapshotView(configuration: .init(wasmFuel: 512)).makeSession()
    private var current: (source: String, program: ScreenModule)?

    func handle(_ source: String, input: ScreenInput) throws -> ScreenFrame {
      try screenCheck(source.utf8.count <= 65536 && input.values.count <= 32)
      let program: ScreenModule
      var ms = 0.0
      if let current, current.source.utf8.elementsEqual(source.utf8) {
        program = current.program
      } else {
        let start = ProcessInfo.processInfo.systemUptime
        compiler.update(SourceFile(name: "Input.swift", source: source))
        let result = try compiler.compile(to: .wasm)
        ms = (ProcessInfo.processInfo.systemUptime - start) * 1000
        program = try ScreenModule(result.bytes)
      }
      let schema = program.schema
      var state = try schema.restore(input)
      var plan = try ScreenGuest(program, state).render(schema)
      if let id = input.tap {
        guard let button = plan.buttons.first(where: { $0.id == id }) else {
          throw ValidationError("Inactive SwiftUI button.")
        }
        var guest = try ScreenGuest(program, state)
        state = try guest.tap(button.action, schema: schema, state: state)
        plan = try ScreenGuest(program, state).render(schema)
      }
      current = (source, program)
      return ScreenFrame(
        screen: schema.name, state: state, labels: plan.labels, buttons: plan.buttons,
        title: plan.title, compileMS: ms, wasmBytes: program.size)
    }
  }
#endif
