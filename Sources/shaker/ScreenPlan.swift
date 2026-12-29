#if !SWIFT_PACKAGE
  import ArgumentParser
  import Foundation
  import ShakerMCP

  /// Decode the guest's current FTV3 tree. Emit only visible content and
  /// actionable controls, but validate the entire tree including modifiers.
  struct ScreenPlan {
    private struct Record {
      let op: Int
      let id: UInt64
      let args: [UInt64]
      let text: String
    }

    var labels: [String] = []
    var buttons: [ScreenButton] = []
    var title: String?

    init(_ bytes: ArraySlice<UInt8>, schema: ScreenSchema) throws {
      var r = ScreenReader(bytes: bytes)
      try screenCheck(r.text(4) == "FTV3" && r.short() == schema.minor)
      let count = try r.short()
      try screenCheck((1...1024).contains(count) && r.word() == bytes.count && r.word() == 0)
      var arities = [
        1, -1, -1, 4, 0, 1, 0, 0, 1, 0, 1, 1, 1, 1, 0, 0, 0, 1, 1, 0, 0, 1, 4, 5, 2, 1,
      ]
      if schema.minor >= 1 {
        arities += Array(repeating: -1, count: 58 - arities.count)
        arities[28] = 2
        arities[29] = 4
        arities[30] = 4
        arities[56] = 1
        arities[57] = 1
      }
      var rows = [Record]()
      for _ in 0..<count {
        let op = try r.byte()
        let n = try r.byte()
        let size = try r.short()
        let id = try r.cell()
        try screenCheck(op < arities.count && arities[op] == n && id != 0 && size <= 32768)
        try screenCheck(size == 0 || [0, 5, 7, 12, 16].contains(op))
        let args = try (0..<n).map { _ in try r.cell() }
        rows.append(Record(op: op, id: id, args: args, text: try r.text(size)))
      }
      try screenCheck(r.bytes.isEmpty)
      var ids = Set<UInt64>()
      var index = 0
      func next() -> Int { index < count ? rows[index].op : -1 }
      func read(_ op: Int, _ id: UInt64? = nil) throws -> Record {
        try screenCheck(index < count && next() == op, "Invalid SwiftUI record order.")
        let row = rows[index]
        index += 1
        if let id {
          try screenCheck(row.id == id)
        } else {
          try screenCheck(ids.insert(row.id).inserted, "Repeated SwiftUI identity.")
        }
        return row
      }
      func real(_ bits: UInt64, _ range: ClosedRange<Double> = 0...65536) throws {
        try screenCheck(range.contains(Double(bitPattern: bits)))
      }
      func color(_ args: [UInt64]) throws {
        for value in args { try real(value, 0...1) }
      }

      let header = try read(0)
      try screenCheck(header.text == schema.name && header.args[0] <= 1)
      if next() == 17 { try screenCheck((1...2).contains(read(17, header.id).args[0])) }
      func view(_ depth: Int) throws {
        try screenCheck(depth <= 32)
        let row = try read(next())
        let id = row.id
        let a = row.args
        switch row.op {
        case 3, 25:
          if row.op == 3 {
            try screenCheck(a[0] <= 1 && a[1] <= 2 && a[2] <= 1 && (a[2] == 1 || a[3] == 0))
            try real(a[3], -65536...65536)
          } else {
            try screenCheck(a[0] <= 8)
          }
          while next() != 4 { try view(depth + 1) }
          _ = try read(4, id)
        case 5:
          try screenCheck(a[0] <= 1)
          labels.append(row.text)
        case 6:
          var text = ""
          while next() != 9 {
            switch next() {
            case 7: text += try read(7, id).text
            case 8:
              let value = try read(8, id).args[0]
              try screenCheck(value <= UInt32.max)
              text += String(Int32(bitPattern: UInt32(value)))
            case 21:
              let choose = try read(21, id).args[0]
              try screenCheck(choose <= 1)
              let yes = try read(7, id).text
              let no = try read(7, id).text
              text += choose == 1 ? yes : no
            default: throw ValidationError("Invalid interpolated text.")
            }
          }
          _ = try read(9, id)
          labels.append(text)
        case 12:
          try screenCheck(schema.actions.contains { $0.id == a[0] })
          buttons.append(ScreenButton(id: id, label: row.text, action: UInt32(a[0])))
        case 18:
          try screenCheck(a[0] <= 1)
          if a[0] == 1 { while next() != 19 { try view(depth + 1) } }
          _ = try read(19, id)
          if a[0] == 0 { while next() != 20 { try view(depth + 1) } }
          _ = try read(20, id)
        case 28:
          try screenCheck(a[0] <= 4 && (a[0] == 1 || a[1] == 0))
          try real(a[1])
          try color(read(29, id).args)
        default: throw ValidationError("Unsupported SwiftUI view.")
        }
        while [10, 11, 13, 14, 15, 16, 22, 23, 24, 30, 56, 57].contains(next()) {
          let modifier = try read(next(), id)
          let b = modifier.args
          switch modifier.op {
          case 10: try screenCheck(b[0] <= 10)
          case 11: try screenCheck(b[0] <= 7)
          case 13: try screenCheck(row.op == 12 && b[0] <= 2)
          case 16: title = modifier.text
          case 22, 30: try color(b)
          case 23:
            for i in [0, 2] {
              try screenCheck(b[i] <= 2 && (b[i] == 1 || b[i + 1] == 0))
              try real(b[i + 1])
            }
            try screenCheck(b[4] <= 8)
          case 24:
            try screenCheck((1...15).contains(b[0]))
            try real(b[1], -65536...65536)
          case 56: try screenCheck(b[0] <= 2)
          case 57: try screenCheck(b[0] <= 8)
          default: break
          }
        }
      }
      try view(1)
      try screenCheck(index == count)
    }
  }
#endif
