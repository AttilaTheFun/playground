import Foundation
import ShakerGeometry
import ShakerScene

/// A square viewing port above or beside the in-game controls. Keep its
/// coordinates in points until drawing, even when the render scale changes.
struct FocusLayout: Equatable {
    let width, height, panelWidth, panelX, panelY: Double
    let left, top, size: Double

    init(width: Double, height: Double, panel: Bool) {
        let w = max(1, width), h = max(1, height)
        self.width = w
        self.height = h
        let side = w > 685 || (w >= 530 && h < 500)
        panelWidth = side ? min(351, max(286, 0.53 * w)) : min(351, max(1, w - 24))
        panelX = side ? min(w * 0.05, 40) + panelWidth * 0.5 : w * 0.5
        panelY = side ? min(h - 138, 0.5 * h + 24) : h - (h > w ? 39 : 22) - 132
        let start = panel && side ? panelX + panelWidth / 2 + 4 : 0
        let header = (h > w ? max(50, h * 0.067) : h < 460 ? 10 : 22) + 46
        let end = panel && !side ? panelY - 134 : h
        size = max(0, min(w - start, end - header))
        left = (start + w - size) * 0.5
        top = header + max(0, (end - header - size) * 0.5)
    }

    struct Pixels: Equatable {
        let x, y, side: Int
    }

    func pixels(width w: Int, height h: Int) -> Pixels? {
        guard w > 0, h > 0, size >= 96 else { return nil }
        let sx = Double(w) / width, sy = Double(h) / height
        let side = Int((size * min(sx, sy)).rounded(.down))
        guard side > 0 else { return nil }
        let x = Int(((left + size * 0.5) * sx).rounded(.down)) - side / 2
        let y = Int(((top + size * 0.5) * sy).rounded(.down)) - side / 2
        return Pixels(x: max(0, min(w - side, x)), y: max(0, min(h - side, y)), side: side)
    }
}

/// A second camera looking into the current tick. The model borrows the
/// island, rotation and orbital motion from Flight without moving its pilot.
struct PlanetFocus {
    let body: FlightPlanet
    let camera: Camera
    let viewport: FocusLayout.Pixels

    init(_ body: FlightPlanet, viewport: FocusLayout.Pixels, yaw: Float, elevation: Float) {
        self.body = body
        self.viewport = viewport
        let target = body.pivot
        let direction = Vector3(sin(yaw) * cos(elevation), sin(elevation), cos(yaw) * cos(elevation))
        // Frame the whole possible orbit so the camera stays still when
        // editing. The tunnel, lighthouse and belfries reach above the trees.
        let fov: Float = 0.85
        let skyline: Float = switch body.id {
        case .ember: 5.6
        case .tide: 4.8
        case .chime: 4.35
        default: 3.3
        }
        let extent = max(body.radius + skyline, OrbitMesh.accentRadius(body, distance: 0))
        let envelope = max(body.radius * 1.8, extent + FlightTuning.Property.orbitRadius.range.upperBound)
        let distance = body.id == .eclipse ? 4.3 * body.radius : envelope / sin(fov * 0.5)
        camera = Camera(eye: target + direction * distance, target: target, verticalFOV: fov)
    }

    /// Aim the full sky through the center of the smaller viewport. This
    /// also keeps the lens of Eclipse in line with the dial underneath it.
    func sky(width: Int, height: Int) -> (direction: Vector3, scale: SIMD2<Float>) {
        let half = Float(viewport.side) * 0.5
        let span = SIMD2(Float(width), Float(height)) * 0.5
        let shift = SIMD2(Float(viewport.x), Float(viewport.y)) + SIMD2(repeating: half) - span
        let focal = half / tan(camera.verticalFOV * 0.5)
        let direction = camera.forward - camera.right * (shift.x / focal) + camera.vertical * (shift.y / focal)
        return (direction, SIMD2(repeating: focal) / span)
    }
}

extension OrbitMesh {
    /// Brass dial at the orbital pivot, with a minute hand for the planet's
    /// phase and a turquoise pin precisely below its moving center.
    mutating func orrery(_ body: FlightPlanet) {
        guard body.id != .eclipse else { return }
        let r = body.radius
        let center = body.pivot - Vector3(0, 1.32 * r, 0)
        let gold = tint(0xffc467), teal = tint(0x59f7df), indigo = tint(0x293868)
        let pin = center + body.center - body.pivot
        let arm = pin - center
        let reach = arm.length
        let sides = 72
        var previous = Vector3(0, 0, 1)
        for i in 1...sides {
            let angle = Float(i) * 2 * .pi / Float(sides)
            let d = Vector3(sin(angle), 0, cos(angle))
            let inner = r * 1.03, outer = r * 1.08
            quad(center + previous * inner, center + previous * outer,
                 center + d * outer, center + d * inner, indigo, glow: 0.64)
            quad(center + previous * outer, center + previous * (outer + 0.016 * r),
                 center + d * (outer + 0.016 * r), center + d * outer, gold, glow: 0.85)
            if i.isMultiple(of: 3) {
                let major = i.isMultiple(of: 18)
                let edge = center + d * inner
                let delta = Vector3(d.z, 0, -d.x) * (r * (major ? 0.034 : 0.019))
                tri(edge + delta, edge - delta, edge - d * (r * (major ? 0.18 : 0.076)), gold, glow: 0.9)
            }
            if reach > 0.025 * r {
                let low = reach - 0.011 * r, high = reach + 0.011 * r
                quad(center + previous * low, center + previous * high,
                     center + d * high, center + d * low, teal, glow: 0.86)
            }
            previous = d
        }
        if reach > 0.025 * r {
            tube(center, center + arm * (r * 1.03 / reach), r * 0.026, r * 0.012, gold, sides: 5, glow: 0.82)
        }
        sphere(pin, Vector3(repeating: 0.068 * r), teal, sides: 8, rings: 5, glow: 0.85)
        tube(pin, body.center - Vector3(0, r * 0.97, 0), r * 0.018, r * 0.009, teal, sides: 5, glow: 0.76)
    }
}
