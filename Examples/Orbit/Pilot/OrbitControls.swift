import Foundation

enum OrbitCommand: Equatable {
    case pause, theater, back, confirm
}

enum WalkControl {
    case touch, keyboard, controller, watching

    var instruction: String {
        switch self {
        case .touch: "Drag Move toward the bell"
        case .keyboard: "Use WASD to reach the bell"
        case .controller: "Left stick toward the bell"
        case .watching: "Walk to the bell"
        }
    }
}

extension Flight {
    var firstWalk: Bool {
        ground == .frost && goal == .frost && encores == 0 && countermelody == nil
            && discoveryAge >= 2.45 && objective == .beacon
    }

    /// The embedded Mac player has a Jump button and keyboard controls. Only
    /// the touch layout has a second button named Pull, Flip or Ring.
    func controlPrompt(keyboard: Bool, trial: TrialPresentation?,
                       walk: WalkControl = .touch) -> (action: String, text: String) {
        switch objective {
        case .beacon where firstWalk:
            let input: WalkControl = keyboard && walk == .touch ? .keyboard : walk
            return (tool.rawValue.capitalized, input.instruction)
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
    private var jumpButton = Button()
    private var actionButton = Button()
    private var checkpoint = false
    private var tool: GravityTool?
    private var commands: [OrbitCommand] = []
    private var dragTurn: Float = 0
    private enum Approach { case waiting, walking(Float), manual }
    private var approach = Approach.waiting
    private(set) var walkControl = WalkControl.touch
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
        if touchMove != .zero { usedTouchControls() }
        if touchMove == .zero, case .walking = approach { approach = .manual }
    }

    func usedTouchControls() { walkControl = .touch }

    /// Pointer deltas are measured in screen points. Bound the accumulated
    /// rotation so the camera stops promptly after a fast flick.
    func look(by delta: SIMD2<Float>) {
        guard delta.x.isFinite, delta.y.isFinite else { return }
        if delta != .zero {
            usedTouchControls()
            approach = .manual
        }
        dragTurn = min(0.38, max(-0.38, dragTurn + delta.x * 0.005))
        adjustPitch(delta.y * 0.004)
    }

    func setJump(_ held: Bool) {
        if held { usedTouchControls() }
        touchJump = held
        updateButtons()
    }

    func setAction(_ held: Bool) {
        if held { usedTouchControls() }
        touchAction = held
        updateButtons()
    }

    func select(_ tool: GravityTool) { self.tool = tool }
    func reset() { checkpoint = true }

    /// Clear held and pending events when a window loses focus.
    func releaseAll() {
        approach = .manual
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
        jumpButton = Button()
        actionButton = Button()
        checkpoint = false
        tool = nil
        commands.removeAll(keepingCapacity: true)
        dragTurn = 0
    }

    /// Physical KeyboardEvent.code names on all platforms, plus MouseRight.
    func key(_ code: String, down: Bool) {
        if !down {
            keys.remove(code)
            updateButtons()
            return
        }
        guard keys.insert(code).inserted else { return }
        walkControl = .keyboard
        updateButtons()
        switch code {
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
        // Idle polls and a held axis must not take the hint back from a tap.
        let wasIdle = padMove == .zero && padLook == .zero
        padMove = Self.stick([left.x, -left.y], deadZone: 0.16)
        padLook = Self.stick(right, deadZone: 0.14)
        suppressed &= buttons
        let active = buttons & ~suppressed
        let pressed = active & ~self.buttons
        if pressed != 0 || (wasIdle && (padMove != .zero || padLook != .zero)) { walkControl = .controller }
        self.buttons = active
        updateButtons()
        if pressed & 1 != 0 { enqueue(.confirm) }
        if pressed & (1 << 1) != 0 { enqueue(.back) }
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

    func sample(for flight: Flight? = nil) -> FlightInput {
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
        // A takeover can start on the guide's jump or a locked device.
        let jump = jumpButton.sample(initiallyHeld: flight?.jumpHeld == true, reset: checkpoint)
        let action = actionButton.sample(initiallyHeld: flight?.actionLock == true, reset: checkpoint)
        var input = FlightInput(move: move, turn: turn, jump: jump, action: action, reset: checkpoint, tool: tool)
        if let flight { input.move = walk(input, in: flight) }
        checkpoint = false
        tool = nil
        return input
    }

    // The ground turns under a stationary pilot. On the first straight
    // touch after a wait, sample the paper arrow once. Record the resulting
    // stick vector so playback never needs to infer the player's intent.
    private func walk(_ input: FlightInput, in flight: Flight) -> SIMD2<Float> {
        let move = input.move
        if flight.guided || (flight.onStrip && flight.emberBell) {
            approach = .waiting
            return move
        }
        if flight.ground == nil {
            // Preserve the waiting state through the drop from Ember’s bell.
            if flight.goal != .ember || !flight.emberBell { approach = .manual }
            return move
        }
        if case .manual = approach { return move }
        let target = flight.objective
        guard flight.encores == 0, flight.countermelody == nil, flight.trail == nil,
              flight.goal != .frost, target == .beacon || target == .cave,
              keys.isEmpty, padMove == .zero, padLook == .zero, buttons == 0, input.turn == 0,
              !input.jump, !input.action, !input.reset, input.tool == nil else {
            approach = .manual
            return move
        }
        guard move != .zero else { return move }
        guard move.y > 0, abs(move.x) < 0.10 * move.y else {
            approach = .manual
            return move
        }
        if case .waiting = approach {
            guard flight.landingAge >= 2, let arrow = WalkingGuide.bearing(flight), arrow.y > 0.84 else {
                approach = .manual
                return move
            }
            // At most 14 degrees. Fade at the edge of either cone.
            let side = min(0.24, max(-0.24, arrow.x * 0.72))
            approach = .walking(side * Flight.smooth((arrow.y - 0.84) / 0.08))
        }
        guard case let .walking(side) = approach else { return move }
        let sine = side * Flight.smooth((0.10 - abs(move.x / move.y)) / 0.07)
        let cosine = (1 - sine * sine).squareRoot()
        return move * cosine + SIMD2(move.y, -move.x) * sine
    }

    private static let actionMask: UInt32 = (1 << 2) | (1 << 7)

    // A second device joining a hold must not fire the ability again.
    private func updateButtons() {
        jumpButton.update(touchJump || keys.contains("Space") || buttons & 1 != 0)
        actionButton.update(touchAction || keys.contains("KeyF") || keys.contains("MouseRight")
            || buttons & Self.actionMask != 0)
    }

    /// Flight detects a new press from consecutive ticks. If the player
    /// releases and presses between samples, give the release its own tick.
    private struct Button {
        private var held = false
        private var presses = 0
        private var previous: Bool?

        mutating func update(_ down: Bool) {
            // Keep a double tap, without playing back a long input backlog.
            if down && !held { presses = min(2, presses + 1) }
            held = down
        }

        mutating func sample(initiallyHeld: Bool, reset: Bool) -> Bool {
            if reset { presses = 0 }
            let down: Bool
            if presses == 0 {
                down = held
            } else if previous ?? initiallyHeld {
                down = false
            } else {
                presses -= 1
                down = true
            }
            previous = down
            return down
        }
    }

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
