import Foundation

// Both touch surfaces use SwiftUI points in the viewport, including on HiDPI screens.
struct PadLayout {
    let width: CGFloat
    let height: CGFloat
    var unit: CGFloat { max(0.01, min(1.28, width / 396, height / 372)) }
    var inset: CGFloat { min(48, max(0, (width - 408) * 0.0625)) }
    var base: CGFloat { height - 111 * unit - (height > 500 ? 24 : 12) }
    var stick: CGPoint { CGPoint(x: 94 * unit + inset, y: base + 7 * unit) }
    var action: CGPoint { CGPoint(x: width - 111 * unit - inset, y: base) }
    // Keep the whole Spin hit target on the action side even on narrow phones.
    var divider: CGFloat { min(width / 2, action.x - 104 * unit) }
    enum Button: String, CaseIterable {
        case jump = "Space"
        case spin = "KeyJ"
        case grab = "KeyK"
        case backflip = "KeyL"
        var size: CGFloat { self == .jump ? 82 : 62 }
        var title: String {
            switch self {
            case .jump: return "Jump"
            case .grab: return "Grab"
            case .spin: return "Spin"
            case .backflip: return Move.backflip.name
            }
        }
    }
    func center(_ b: Button) -> CGPoint {
        let p = action
        switch b {
        case .jump: return CGPoint(x: p.x, y: p.y + 54 * unit)
        case .spin: return CGPoint(x: p.x - 65 * unit, y: p.y - 4 * unit)
        case .grab: return CGPoint(x: p.x + 65 * unit, y: p.y - 4 * unit)
        case .backflip: return CGPoint(x: p.x, y: p.y - 61 * unit)
        }
    }
    func button(at p: CGPoint) -> Button? {
        var best: Button?
        var closest = CGFloat.infinity
        for b in Button.allCases {
            let c = center(b)
            let d = hypot(p.x - c.x, p.y - c.y) / unit
            if d < b.size / 2 + 8 && d < closest {
                best = b
                closest = d
            }
        }
        return best
    }
}

struct TouchPad: Equatable {
    var steering = false
    var axis = CGPoint.zero
    var button: PadLayout.Button?
    var steer: Float {
        let x = Float(axis.x)
        return (x < 0 ? -1 : 1) * max(0, abs(x) - 0.12) / 0.88
    }
    var boost: Bool { axis.y < -0.52 }
    var brake: Bool { axis.y > 0.52 }

    mutating func steer(to point: CGPoint?, in layout: PadLayout) {
        steering = point != nil
        guard let point else { axis = .zero; return }
        let dx = (point.x - layout.stick.x) / layout.unit
        let dy = (point.y - layout.stick.y) / layout.unit
        let radius = max(49, hypot(dx, dy))
        axis = CGPoint(x: dx / radius, y: dy / radius)
    }

    // Sliding off Jump onto a trick counts as one additional press.
    mutating func press(_ point: CGPoint?, in layout: PadLayout) -> String? {
        guard let point else { button = nil; return nil }
        guard let next = layout.button(at: point), button != next,
            button == nil || button == .jump else { return nil }
        button = next
        return next.rawValue
    }
}
