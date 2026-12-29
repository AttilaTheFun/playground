import Foundation
import ShakerOffline

extension GameFrame {
  /// Sample pixel centers in the same logical viewport as the web player.
  public func png() throws -> Data {
    try validate()
    let width = 360
    let height = 600
    var rgb = Array(repeating: UInt8(0), count: width * height * 3)
    for mark in marks {
      let kind = mark[0]
      let ink = UInt32(mark[1])
      let x = mark[2]
      let y = mark[3]
      let a = mark[4]
      let b = mark[5]
      let c = mark[6]
      let d = mark[7]
      var left: Float
      var right: Float
      var top: Float
      var bottom: Float
      switch kind {
      case 1:
        left = min(x, x + a)
        right = max(x, x + a)
        top = min(y, y + b)
        bottom = max(y, y + b)
      case 2:
        guard a > 0 && b > 0 else { continue }
        left = x - a
        right = x + a
        top = y - b
        bottom = y + b
      default:
        guard (a - x) * (d - y) != (c - x) * (b - y) else { continue }
        left = min(x, a, c)
        right = max(x, a, c)
        top = min(y, b, d)
        bottom = max(y, b, d)
      }
      let x0 = max(0, Int(floor(left)))
      let x1 = min(width, Int(ceil(right)))
      let y0 = max(0, Int(floor(top)))
      let y1 = min(height, Int(ceil(bottom)))
      guard x0 < x1, y0 < y1 else { continue }
      for row in y0..<y1 {
        let v = Float(row) + 0.5
        for col in x0..<x1 {
          let u = Float(col) + 0.5
          switch kind {
          case 1:
            guard u >= left, u < right, v >= top, v < bottom else { continue }
          case 2:
            let dx = (u - x) / a
            let dy = (v - y) / b
            guard dx * dx + dy * dy <= 1 else { continue }
          default:
            let s = (a - x) * (v - y) - (b - y) * (u - x)
            let t = (c - a) * (v - b) - (d - b) * (u - a)
            let w = (x - c) * (v - d) - (y - d) * (u - c)
            if min(s, t, w) < 0 && max(s, t, w) > 0 { continue }
          }
          let index = 3 * (row * width + col)
          rgb[index] = UInt8(truncatingIfNeeded: ink >> 16)
          rgb[index + 1] = UInt8(truncatingIfNeeded: ink >> 8)
          rgb[index + 2] = UInt8(truncatingIfNeeded: ink)
        }
      }
    }
    return Image(width: width, height: height, rgb: rgb).png()
  }
}
