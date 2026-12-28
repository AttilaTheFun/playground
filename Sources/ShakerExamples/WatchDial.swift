import Foundation
import ShakerGeometry
import ShakerMaterials
import ShakerScene

extension PocketWatch {
    static var dial: Node {
        let numerals = ["XII", "I", "II", "III", "IIII", "V", "VI", "VII", "VIII", "IX", "X", "XI"]
        return Node("dial", name: "Porcelain chapter ring") {
            band("support", 16.31, 23.62, 1.9, -0.36, gold)
            band("porcelain", 16.65, 23.57, 1.04, 1.07, enamel)
            wire("outside", 23.22, 0.063, 1.59, gold)
            wire("inside", 16.61, 0.359, 1.289, gold)
            wire("border", 17.24, 0.047, 1.59, onyx)
            wire("track", 21.39, 0.048, 1.59, onyx)
            wire("rail", 22.87, 0.05, 1.59, onyx)
            for i in 0..<60 {
                let a = -tau * Float(i) / 60
                let major = i.isMultiple(of: 5)
                let wide: Float = major ? 0.394 : 0.126
                let h: Float = major ? 1.43 : 0.98
                bar("mark-\(i)", [wide, h, 0.055], polar(22.13, a + .pi / 2, 1.606), onyx).rotated(a, around: axle)
                if major {
                    let number = i / 5
                    numeral(numerals[number]).rotated(a, around: axle).positioned(polar(19.27, a + .pi / 2, 1.625))
                    disk("pin-\(i)", 0.181, 0.06, 0, i == 0 ? vermilion : gold).positioned(
                        polar(22.13, a + .pi / 2, 1.635))
                }
            }
        }
    }
    static func numeral(_ word: String) -> Node {
        let characters = Array(word)
        let widths: [Float] = characters.map { $0 == "I" ? 1.04 : 1.845 }
        var left = -widths.reduce(0, +) / 2
        var glyphs: [Node] = []
        for (index, letter) in characters.enumerated() {
            let w = widths[index]
            let glyph = Node("glyph-\(index)") {
                if letter == "I" {
                    bar("stem", [0.388, 2.81, 0.064], .zero, onyx)
                } else if letter == "X" {
                    prism("thick", [[-0.821, 1.4], [-0.368, 1.4], [0.82, -1.4], [0.35, -1.4]], 0.067, 0, onyx)
                    prism(
                        "hair", [[0.704, 1.4], [0.534, 1.4], [-0.784, -1.4], [-0.622, -1.4]], 0.059, 0, onyx)
                } else {
                    prism(
                        "vee",
                        [
                            [-0.84, 1.4], [-0.392, 1.4], [0.11, -0.663], [0.648, 1.4], [0.808, 1.4],
                            [0.091, -1.45], [-0.128, -1.45],
                        ], 0.065, 0, onyx)
                }
                for i in 0..<2 {
                    if i == 0 || letter != "V" {
                        let y: Float = i == 0 ? 1.371 : -1.371
                        if letter == "I" {
                            bar("serif-\(i)", [0.872, 0.125, 0.071], [0, y, 0], onyx)
                        } else {
                            for j in 0..<2 {
                                let x: Float = j == 0 ? -0.61 : 0.61
                                bar("serif-\(i)-\(j)", [0.64, 0.12, 0.07], [x, y, 0], onyx)
                            }
                        }
                    }
                }
            }.positioned([left + w / 2, 0, 0])
            glyphs.append(glyph)
            left += w
        }
        return Node(word) { glyphs }
    }

    static func hand(_ id: String, length: Float, width: Float) -> Node {
        let side: [Point2] = [
            [0, -2.45], [0.73, -1.73], [0.678, 0.3], [0.406, 2.3], [0.491, length * 0.54],
            [1.123, length * 0.698], [0.71, length * 0.802], [0, length],
        ]
        let outline = side + side.dropFirst().dropLast().reversed().map { Point2(-$0.x, $0.y) }
        return Node(id) {
            prism("edge", outline, 0.128, 0, gold)
            prism("blade", outline, 0.061, 0.089, blue).scaled([0.759, 0.966, 1])
            prism(
                "inlay", [[0, 2.7], [0.212, length * 0.698], [0, length * 0.879], [-0.212, length * 0.698]], 0.033,
                0.127, enamel)
        }.scaled([width, 1, 1])
    }
    static var hands: Node {
        Node("hands") {
            hand("hour", length: 14.35, width: 1.14).rotated(0.976, around: axle).positioned([0, 0, 2.112])
            hand("minute", length: 21.25, width: 0.879).rotated(-0.836, around: axle).positioned([0, 0, 2.44])
            Node("second") {
                prism(
                    "needle", [[-0.137, -4.47], [0.137, -4.47], [0.052, 21.92], [0, 22.7], [-0.052, 21.92]], 0.086,
                    0, vermilion)
                wire("poise", 0.82, 0.161, 0, vermilion).positioned([0, -5.13, 0])
            }.rotated(-tau * 26 / 60, around: axle).positioned([0, 0, 2.867])
            disk("collet", 1.067, 0.21, 2.939, gold)
            disk("head", 0.738, 0.154, 3.086, blue)
            wire("trim", 0.397, 0.066, 3.16, gold)
            disk("pin", 0.291, 0.147, 3.124, ruby)
        }
    }
}
