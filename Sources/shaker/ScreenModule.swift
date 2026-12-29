#if !SWIFT_PACKAGE
  import ArgumentParser
  import Foundation
  import ShakerMCP
  import WasmKit

  func screenCheck(_ valid: Bool, _ message: String = "Invalid FTLS screen.") throws {
    if !valid { throw ValidationError(message) }
  }

  /// FTV3 numbers may be unaligned. Decode explicitly and reject a span
  /// before looking at its contents, even inside a length-delimited section.
  struct ScreenReader {
    var bytes: ArraySlice<UInt8>

    mutating func take(_ n: Int) throws -> ArraySlice<UInt8> {
      try screenCheck(n >= 0 && n <= bytes.count, "Incomplete SwiftUI data.")
      defer { bytes = bytes.dropFirst(n) }
      return bytes.prefix(n)
    }

    mutating func number(_ n: Int) throws -> UInt64 {
      try take(n).reversed().reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
    }

    mutating func byte() throws -> Int { Int(try number(1)) }
    mutating func short() throws -> Int { Int(try number(2)) }
    mutating func word() throws -> UInt32 { UInt32(try number(4)) }
    mutating func cell() throws -> UInt64 { try number(8) }

    mutating func text(_ size: Int) throws -> String {
      guard let text = String(bytes: try take(size), encoding: .utf8) else {
        throw ValidationError("Invalid SwiftUI text.")
      }
      return text
    }

    mutating func name(_ size: Int) throws -> String {
      try screenCheck((1...128).contains(size))
      let value = try text(size)
      try screenCheck(value.wholeMatch(of: /[A-Za-z_][A-Za-z_0-9]*/) != nil)
      return value
    }

    mutating func leb() throws -> Int {
      var value = 0
      for shift in stride(from: 0, through: 28, by: 7) {
        let b = try byte()
        value |= (b & 127) << shift
        if b < 128 && value <= Int(UInt32.max) { return value }
      }
      throw ValidationError("Invalid SwiftUI Wasm length.")
    }
  }

  struct ScreenSchema {
    let minor: Int
    let name: String
    let slots: [(key: String, initial: ScreenValue)]
    let actions: [(id: UInt32, mask: UInt32)]

    init(_ bytes: ArraySlice<UInt8>) throws {
      var r = ScreenReader(bytes: bytes)
      try screenCheck(bytes.count <= 8192 && r.text(4) == "FTS3")
      minor = try r.short()
      try screenCheck(minor <= 1, "This headless host supports FTLS scalar screens through FTV3.1.")
      try screenCheck(r.short() == bytes.count)
      let count = try r.byte()
      let inputs = try r.byte()
      let taps = try r.byte()
      let size = try r.byte()
      try screenCheck(count <= 32 && inputs == 0 && taps <= 64 && r.word() == 0)
      name = try r.name(size)
      var properties: [(String, ScreenValue)] = []
      for _ in 0..<count {
        let type = try r.byte()
        let size = try r.byte()
        try screenCheck(r.short() == 0)
        let raw = try r.cell()
        let key = try r.name(size)
        try screenCheck(!properties.contains { $0.0 == key })
        let value: ScreenValue
        switch type {
        case 1 where raw <= UInt32.max: value = .integer(Int32(bitPattern: UInt32(raw)))
        case 2 where raw <= 1: value = .boolean(raw == 1)
        default: throw ValidationError("Invalid SwiftUI state.")
        }
        properties.append((key, value))
      }
      slots = properties
      var bindings: [(UInt32, UInt32)] = []
      for _ in 0..<taps {
        let id = try r.word()
        let mask = try r.word()
        try screenCheck(id != 0 && !bindings.contains { $0.0 == id } && mask >> count == 0)
        try screenCheck(r.byte() == 1 && r.number(7) == 0)
        bindings.append((id, mask))
      }
      actions = bindings
      try screenCheck(r.bytes.isEmpty)
    }

    func restore(_ previous: ScreenInput) throws -> [String: ScreenValue] {
      var state: [String: ScreenValue] = [:]
      for (key, initial) in slots {
        guard previous.screen == name, let old = previous.values[key] else {
          state[key] = initial
          continue
        }
        switch (initial, old) {
        case (.integer, .integer), (.boolean, .boolean): state[key] = old
        default: throw ValidationError("Changed the type of \(key). Run again with reset.")
        }
      }
      return state
    }
  }

  /// Accept only the bounded module shape emitted by FTLS. WasmKit validates
  /// the instructions and signatures. No externally supplied Wasm is accepted.
  struct ScreenModule {
    let schema: ScreenSchema
    let module: WasmKit.Module
    let size: Int

    init(_ wasm: [UInt8]) throws {
      size = wasm.count
      try screenCheck(size <= 1_048_576)
      var r = ScreenReader(bytes: wasm[...])
      try screenCheck(r.word() == 0x6d73_6100 && r.word() == 1)
      var parts: [Int: ScreenReader] = [:]
      for id in [1, 3, 5, 6, 7, 10, 11] {
        try screenCheck(r.byte() == id, "Unexpected SwiftUI Wasm section.")
        let length = try r.leb()
        parts[id] = ScreenReader(bytes: try r.take(length))
      }
      try screenCheck(r.bytes.isEmpty)
      // Exactly one private, fixed 64 KiB page and one fuel global.
      try screenCheck(parts[5]!.bytes.elementsEqual([1, 1, 1, 1]))
      try screenCheck(parts[6]!.bytes.elementsEqual([1, 127, 1, 65, 0, 11]))
      var functions = parts[3]!
      var types = parts[1]!
      var code = parts[10]!
      let count = try functions.leb()
      let typeCount = try types.leb()
      try screenCheck(
        (1...256).contains(count) && (1...256).contains(typeCount) && code.leb() == count)
      var arities: [Int] = []
      for _ in 0..<typeCount {
        try screenCheck(types.byte() == 96)
        let n = try types.leb()
        try screenCheck(n == 0 || (n == 1 && types.byte() == 127))
        try screenCheck(types.leb() == 1 && types.byte() == 127)
        arities.append(n)
      }
      var parameters: [Int] = []
      for _ in 0..<count {
        let index = try functions.leb()
        try screenCheck(index < typeCount)
        parameters.append(arities[index])
        let n = try code.leb()
        _ = try code.take(n)
      }
      try screenCheck(functions.bytes.isEmpty && code.bytes.isEmpty && types.bytes.isEmpty)
      var data = parts[11]!
      let segments = try data.leb()
      try screenCheck(segments == 1 || segments == 2)
      func segment(_ address: Int) throws -> ArraySlice<UInt8> {
        try screenCheck(
          data.leb() == 0 && data.byte() == 65 && data.leb() == address && data.byte() == 11)
        let n = try data.leb()
        return try data.take(n)
      }
      schema = try ScreenSchema(segment(0))
      if segments == 2 { try screenCheck(segment(16384).count <= 49152) }
      try screenCheck(data.bytes.isEmpty)
      var exports = parts[7]!
      var names = Set(
        ["memory", "ftls_plan3"] + schema.actions.indices.map { "ftls_action3_\($0)" })
      let n = try exports.leb()
      try screenCheck(n == names.count)
      for _ in 0..<n {
        let size = try exports.leb()
        let key = try exports.name(size)
        let kind = try exports.byte()
        let index = try exports.leb()
        try screenCheck(names.remove(key) != nil)
        try screenCheck(
          key == "memory"
            ? kind == 2 && index == 0
            : kind == 0 && index < parameters.count && parameters[index] == 0)
      }
      try screenCheck(exports.bytes.isEmpty)
      module = try parseWasm(bytes: wasm)
      try screenCheck(module.imports.isEmpty)
    }
  }
#endif
