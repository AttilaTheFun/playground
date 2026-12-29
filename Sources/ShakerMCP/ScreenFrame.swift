import Foundation

/// Scalar state is expressed as the same signed wasm32 Int or Bool a
/// project reads. Never store pointers into the previous guest instance.
public enum ScreenValue: Codable, Equatable, Sendable {
  case integer(Int32)
  case boolean(Bool)

  public init(from decoder: Decoder) throws {
    let container = try decoder.singleValueContainer()
    if let flag = try? container.decode(Bool.self) {
      self = .boolean(flag)
    } else {
      self = .integer(try container.decode(Int32.self))
    }
  }

  public func encode(to encoder: Encoder) throws {
    var container = encoder.singleValueContainer()
    switch self {
    case .integer(let value): try container.encode(value)
    case .boolean(let value): try container.encode(value)
    }
  }

  public var bits: UInt64 {
    switch self {
    case .integer(let value): UInt64(UInt32(bitPattern: value))
    case .boolean(let value): value ? 1 : 0
    }
  }
}

public struct ScreenInput: Codable, Sendable {
  public let screen: String?
  public let values: [String: ScreenValue]
  public let tap: String?
}

public struct ScreenButton: Codable, Sendable {
  public let id: String
  public let label: String
  public let action: UInt32

  public init(id: UInt64, label: String, action: UInt32) {
    self.id = String(id)
    self.label = label
    self.action = action
  }
}

/// A headless inspection of the actual guest plan, in view order.
public struct ScreenFrame: Codable, Sendable {
  public let screen: String
  public let state: [String: ScreenValue]
  public let labels: [String]
  public let buttons: [ScreenButton]
  public let title: String?
  public let compileMS: Double
  public let wasmBytes: Int

  public init(
    screen: String, state: [String: ScreenValue], labels: [String],
    buttons: [ScreenButton], title: String?, compileMS: Double, wasmBytes: Int
  ) {
    self.screen = screen
    self.state = state
    self.labels = labels
    self.buttons = buttons
    self.title = title
    self.compileMS = compileMS
    self.wasmBytes = wasmBytes
  }

  public static func recognizes(_ data: Data) -> Bool {
    guard let source = String(data: data, encoding: .utf8) else { return false }
    return source.range(of: #"(?m)^\s*import[ \t]+SwiftUI\b"#, options: .regularExpression) != nil
  }
}
