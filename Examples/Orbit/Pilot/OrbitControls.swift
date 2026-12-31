import Foundation

enum OrbitCommand: Equatable {
    case pause, theater, back, confirm
}

extension Flight {
    /// The embedded Mac player has a Jump button and keyboard controls. Only
    /// the touch layout has a second button named Pull, Flip or Ring.
    func controlPrompt(keyboard: Bool, trial: TrialPresentation?) -> (action: String, text: String) {
        switch objective {
        case .trial:
            return ((trial?.tool ?? tool).rawValue.capitalized, hint)
        case .pearl:
            return ("Pull", keyboard ? "Hold F to catch the pearl" : "Hold Pull to catch the pearl")
        case .latch:
            return ("Flip", keyboard ? "Press F to walk the ceiling" : "Tap Flip to walk the ceiling")
        case .resonance:
            guard chimeReady && !actionLock else { return ("Ring", hint) }
            return ("Ring", keyboard ? "Press F to ring now" : "Tap Ring now")
        default:
            return (tool.rawValue.capitalized, hint)
        }
    }
}

/// Hold inputs independently for each device. The game consumes one sample
/// per fixed simulation tick, regardless of display and input event rates.
@MainActor final class OrbitControls {
    private var touchMove = SIMD2<Float>.zero
    private var touchJump = false
    private var touchAction = false
    private var keys: Set<String> = []
    private var padMove = SIMD2<Float>.zero
    private var padLook = SIMD2<Float>.zero
    private var buttons: UInt32 = 0
    private var suppressed: UInt32 = 0
    private var jumpTap = false
    private var actionTap = false
    private var checkpoint = false
    private var tool: GravityTool?
    private var commands: [OrbitCommand] = []
    private var dragTurn: Float = 0
    private(set) var pitch: Float = 0
    let devices = OrbitDevices()

    func resetView() { pitch = 0; dragTurn = 0 }
    func activate() { devices.activate(self) }
    func poll() { devices.poll(self) }
    func deactivate() {
        devices.deactivate()
        releaseAll()
    }

    /// The virtual stick is normalized and points forward at +Y.
    func setMove(_ v: SIMD2<Float>) {
        touchMove = Self.stick(v, deadZone: 0.05)
    }

    /// Pointer deltas are measured in screen points. Bound the accumulated
    /// rotation so the camera stops promptly after a fast flick.
    func look(by delta: SIMD2<Float>) {
        guard delta.x.isFinite, delta.y.isFinite else { return }
        dragTurn = min(0.38, max(-0.38, dragTurn + delta.x * 0.005))
        adjustPitch(delta.y * 0.004)
    }

    func setJump(_ held: Bool) {
        if held && !touchJump { jumpTap = true }
        touchJump = held
    }

    func setAction(_ held: Bool) {
        if held && !touchAction { actionTap = true }
        touchAction = held
    }

    func select(_ tool: GravityTool) { self.tool = tool }
    func reset() { checkpoint = true }

    /// Clear held and pending events when a window loses focus.
    func releaseAll() {
        touchMove = .zero
        touchJump = false
        touchAction = false
        keys.removeAll(keepingCapacity: true)
        padMove = .zero
        padLook = .zero
        // A title or pause transition can occur in the middle of a press.
        // Ignore the same physical buttons until their next release.
        suppressed |= buttons
        buttons = 0
        jumpTap = false
        actionTap = false
        checkpoint = false
        tool = nil
        commands.removeAll(keepingCapacity: true)
        dragTurn = 0
    }

    /// Physical KeyboardEvent.code names on all platforms, plus MouseRight.
    func key(_ code: String, down: Bool) {
        if !down { keys.remove(code); return }
        guard keys.insert(code).inserted else { return }
        switch code {
        case "Space": jumpTap = true
        case "KeyF", "MouseRight": actionTap = true
        case "KeyR": reset()
        case "Digit1": select(.attract)
        case "Digit2": select(.repel)
        case "Digit3": select(.anchor)
        case "Digit4": select(.tether)
        case "KeyP": enqueue(.pause)
        case "KeyT": enqueue(.theater)
        case "Escape": enqueue(.back)
        case "Enter": enqueue(.confirm)
        default: break
        }
    }

    /// Standard Gamepad axes (+Y down), with bit N for button N.
    func gamepad(left: SIMD2<Float>, right: SIMD2<Float>, buttons: UInt32) {
        padMove = Self.stick([left.x, -left.y], deadZone: 0.16)
        padLook = Self.stick(right, deadZone: 0.14)
        suppressed &= buttons
        let active = buttons & ~suppressed
        let pressed = active & ~self.buttons
        self.buttons = active
        if pressed & 1 != 0 {
            jumpTap = true
            enqueue(.confirm)
        }
        if pressed & (1 << 1) != 0 { enqueue(.back) }
        if pressed & Self.actionMask != 0 { actionTap = true }
        if pressed & (1 << 8) != 0 { enqueue(.theater) }
        if pressed & (1 << 9) != 0 { enqueue(.pause) }
        if pressed & (1 << 12) != 0 { select(.attract) }
        if pressed & (1 << 15) != 0 { select(.repel) }
        if pressed & (1 << 13) != 0 { select(.anchor) }
        if pressed & (1 << 14) != 0 { select(.tether) }
    }

    func nextCommand() -> OrbitCommand? {
        commands.isEmpty ? nil : commands.removeFirst()
    }

    func sample() -> FlightInput {
        let right: Float = keys.contains("KeyD") ? 1 : 0
        let left: Float = keys.contains("KeyA") ? 1 : 0
        let forward: Float = keys.contains("KeyW") || keys.contains("ArrowUp") ? 1 : 0
        let back: Float = keys.contains("KeyS") || keys.contains("ArrowDown") ? 1 : 0
        let keyboard = SIMD2<Float>(right - left, forward - back)
        let move = Self.stick(keyboard + touchMove + padMove, deadZone: 0)
        let arrows: Float = (keys.contains("ArrowRight") ? 1 : 0) - (keys.contains("ArrowLeft") ? 1 : 0)
        let radiansPerTick = 2.8 * Flight.dt
        let pan = min(1, max(-1, dragTurn / radiansPerTick))
        dragTurn -= pan * radiansPerTick
        let turn = min(1, max(-1, arrows + padLook.x + pan))
        adjustPitch(padLook.y * 1.8 * Flight.dt)
        if checkpoint { pitch = 0; dragTurn = 0 }
        let jump = jumpTap || touchJump || keys.contains("Space") || buttons & 1 != 0
        let action = actionTap || touchAction || keys.contains("KeyF") || keys.contains("MouseRight")
            || buttons & Self.actionMask != 0
        let input = FlightInput(move: move, turn: turn, jump: jump, action: action, reset: checkpoint, tool: tool)
        jumpTap = false
        actionTap = false
        checkpoint = false
        tool = nil
        return input
    }

    private static let actionMask: UInt32 = (1 << 2) | (1 << 7)

    private static func stick(_ v: SIMD2<Float>, deadZone: Float) -> SIMD2<Float> {
        let length = (v.x * v.x + v.y * v.y).squareRoot()
        guard length.isFinite, length > deadZone else { return .zero }
        let scale = (min(1, length) - deadZone) / (1 - deadZone)
        return v * (scale / length)
    }

    private func adjustPitch(_ delta: Float) {
        pitch = min(0.75, max(-0.75, pitch + delta))
    }

    private func enqueue(_ command: OrbitCommand) {
        if commands.count < 8 { commands.append(command) }
    }
}
