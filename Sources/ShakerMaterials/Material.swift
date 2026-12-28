import Foundation
import ShakerGeometry

/// Smooth lattice noise in object space. Use the same small integer
/// polynomial in the Metal viewport to keep weathering stable across views.
private func weatherNoise(_ p: Vector3) -> Float {
    let base = Vector3(floor(p.x), floor(p.y), floor(p.z))
    let local = p - base
    let s = local * local * (3 - 2 * local)
    let index = base.x + 57 * base.y + 113 * base.z
    func hash(_ i: Float) -> Float {
        let k = i - floor(i / 251) * 251
        let v = (k * 41 + 29) * k
        return (v - floor(v / 251) * 251) / 251
    }
    func line(_ i: Float) -> Float { hash(i) * (1 - s.x) + hash(i + 1) * s.x }
    func plane(_ i: Float) -> Float { line(i) * (1 - s.y) + line(i + 57) * s.y }
    return plane(index) * (1 - s.z) + plane(index + 113) * s.z
}

/// All reflectance and radiance values are linear RGB.
public struct Surface: Equatable, Hashable, Codable, Sendable {
    public var color: Vector3
    public var metallic: Float
    public var roughness: Float
    public var emission: Vector3
    public var opacity: Float

    public init(
        _ color: Vector3, metallic: Float = 0, roughness: Float = 0.5,
        emission: Vector3 = .zero, opacity: Float = 1
    ) {
        self.color = color
        self.metallic = metallic
        self.roughness = roughness
        self.emission = emission
        self.opacity = opacity
    }

    public var isValid: Bool {
        color.finite && emission.finite && (0...1).contains(roughness) && (0...1).contains(metallic)
            && (0...1).contains(opacity) && (0..<3).allSatisfy { (0...1).contains(color[$0]) && emission[$0] >= 0 }
    }
}

/// Sample in object space, so moving a chair doesn't slide its grain.
public struct Material: Hashable, Codable, Sendable {
    public enum Pattern: String, Codable, CaseIterable, Sendable {
        case solid, wood, marble, linen, leather, ceramic, brushed
    }
    public enum Finish: String, Codable, CaseIterable, Sendable {
        case varnish, scratches, dust, rust, wet, dirt
    }
    public struct Layer: Hashable, Codable, Sendable {
        public var finish: Finish
        public var amount: Float
        public init(_ finish: Finish, amount: Float) {
            self.finish = finish
            self.amount = amount
        }
    }
    public var name: String
    public var base: Surface
    public var pattern: Pattern
    public var frequency: Float
    public var layers: [Layer]

    public init(
        _ name: String, _ color: Vector3, metallic: Float = 0, roughness: Float = 0.5,
        emission: Vector3 = .zero, opacity: Float = 1, pattern: Pattern = .solid, frequency: Float = 1
    ) {
        self.name = name
        base = Surface(color, metallic: metallic, roughness: roughness, emission: emission, opacity: opacity)
        self.pattern = pattern
        self.frequency = frequency
        layers = []
    }

    public static let clay = Material("Clay", [0.64, 0.57, 0.47], roughness: 0.65)
    public static let oak = Material("Oak", [0.48, 0.24, 0.09], roughness: 0.55, pattern: .wood)
    public static let walnut = Material("Walnut", [0.21, 0.072, 0.029], roughness: 0.38, pattern: .wood)
    public static let steel = Material(
        "Brushed steel", [0.57, 0.61, 0.65], metallic: 1, roughness: 0.29, pattern: .brushed)
    public static let brass = Material("Brass", [0.92, 0.57, 0.18], metallic: 1, roughness: 0.23)
    public static let porcelain = Material("Porcelain", [0.89, 0.86, 0.8], roughness: 0.22, pattern: .ceramic)

    public var isValid: Bool {
        base.isValid && frequency.isFinite && frequency > 0 && layers.count <= 48
            && layers.allSatisfy { (0...1).contains($0.amount) }
    }

    public func applying(_ finish: Finish, amount: Float) -> Self {
        var copy = self
        copy.layers.append(Layer(finish, amount: amount))
        return copy
    }

    public func sample(at point: Vector3, normal: Vector3) -> Surface {
        var surface = base
        let p = point * frequency
        let grain = sin(18 * p.x + sin(4 * p.y + 5 * p.z)) * sin(9 * p.z - 2 * p.x)
        let fleck = sin(p.x * 121 + p.y * 201) * cos(p.z * 153 - p.x * 169)
        switch pattern {
        case .solid: break
        case .wood:
            let ring = sin(93 * p.z + 24 * p.y + 3 * grain + 2 * sin(3 * p.x))
            surface.color *= 0.85 + 0.12 * ring + 0.09 * grain + 0.025 * fleck
        case .marble:
            let vein = abs(sin(12 * p.x + 6 * p.z + 2 * grain + 0.16 * fleck))
            surface.color *= 0.95 - 0.38 * max(0, 1 - vein * 7) + 0.045 * grain
        case .linen:
            surface.color *= 0.93 + 0.07 * sin(530 * (p.x + p.z)) * sin(581 * (p.y - p.z))
            surface.roughness += fleck * 0.045
        case .leather:
            surface.color *= 0.89 + 0.075 * fleck + 0.05 * grain
            surface.roughness += fleck * 0.07
        case .ceramic:
            surface.color *= 0.97 + 0.03 * fleck
        case .brushed:
            surface.roughness += sin(980 * (p.z + p.y) + grain * 4) * 0.055
        }
        for layer in layers {
            let t = layer.amount
            switch layer.finish {
            case .varnish:
                surface.roughness += (0.16 - surface.roughness) * t
                surface.color *= 1 - 0.08 * t
            case .scratches:
                let mask = t * max(0, 1 - 40 * abs(sin(420 * p.x + 31 * p.z + grain))) * (fleck + 1) * 0.5
                surface.roughness += mask * 0.4
                surface.color += Vector3(repeating: mask * 0.15)
            case .dust:
                let mask = max(0, normal.y) * t * (0.75 + 0.25 * grain)
                surface.color += (Vector3(0.62, 0.56, 0.46) - surface.color) * mask
                surface.roughness += (0.95 - surface.roughness) * mask
                surface.metallic *= 1 - mask
            case .rust:
                let q = p + Vector3(0.254, 0.371, 0.089)
                let mottling =
                    0.55 * weatherNoise(q * 12) + 0.27 * weatherNoise(q * 37) + 0.18 * weatherNoise(q * 141)
                let mask = min(1, max(0, (t + mottling - 1) * 17))
                let oxide = Vector3(0.39, 0.091, 0.016) * (0.3 + 0.95 * weatherNoise(q * 78))
                surface.color += (oxide - surface.color) * mask
                surface.metallic *= 1 - mask
                surface.roughness += (0.9 - surface.roughness) * mask
            case .wet:
                surface.color *= 1 - 0.24 * t
                surface.roughness += (0.065 - surface.roughness) * t
            case .dirt:
                let mask = t * (0.5 + 0.35 * grain + 0.15 * fleck)
                surface.color *= 1 - 0.72 * mask
                surface.roughness += (0.92 - surface.roughness) * mask
            }
        }
        for k in 0..<3 { surface.color[k] = min(1, max(0, surface.color[k])) }
        surface.roughness = min(1, max(0.025, surface.roughness))
        return surface
    }
}

public protocol MaterialModifier: Sendable {
    func apply(to material: Material) -> Material
}
