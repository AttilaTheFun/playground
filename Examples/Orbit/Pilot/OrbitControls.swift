import Foundation

enum OrbitCommand: Equatable {
    case pause, theater, back, confirm
    case playPause, lastJump, seek(Int), playHere
    case navigate(Int)
}

/// The D-pad follows reading order. Without an explicit move, confirm
/// keeps its usual meaning even if Listen or Retry save sits above Resume.
struct FlightMenu: Equatable {
    enum Item: String {
        case begin, resumeSave, watch, flights, trials, watchTrials, back
        case listen, retrySave, openNewerSave, resume, checkpoint, countermelody, encore, explore, theater, mute, title
    }

    let primary: Item
    let items: [Item]

    static func title(saved: Bool, unlocked: Bool, compact: Bool, list: Bool) -> Self {
        let primary: Item = saved ? .resumeSave : .begin
        if !list {
            return Self(primary: primary, items: [primary, saved || unlocked || compact ? .flights : .watch])
        }
        var items: [Item] = saved ? [.resumeSave] : []
        items += [.begin, .watch]
        if unlocked { items += [.trials, .watchTrials] }
        return Self(primary: primary, items: items + [.back])
    }

    static func pause(complete: Bool, listen: Bool, issue: FlightLog.SaveIssue?, theater: Bool) -> Self {
        var items: [Item] = []
        if !complete && listen { items.append(.listen) }
        if issue == .storage { items.append(.retrySave) }
        if issue == .conflict { items.append(.openNewerSave) }
        items += complete ? [.countermelody, .encore, .explore] : [.resume, .checkpoint]
        if theater { items.append(.theater) }
        return Self(primary: complete ? .countermelody : .resume, items: items + [.mute, .title])
    }

    func select(_ item: Item?, step: Int = 0) -> Item {
        guard let index = items.firstIndex(of: item ?? primary) ?? items.firstIndex(of: primary) else { return primary }
        return items[(index + items.count + step.signum()) % items.count]
    }
}

/// Standard gamepads identify positions. Only native controllers tell us
/// the button names, which can differ even for the same physical layout.
struct PadButtons: Equatable, Sendable {
    var jump: String
    var action: String
    var retry: String
    var face: String

    init(jump: String? = nil, action: String? = nil, retry: String? = nil, face: String? = nil) {
        func label(_ name: String?, _ fallback: String) -> String {
            guard let name, !name.isEmpty, name.count <= 14, !name.contains(where: \.isNewline),
                  !name.allSatisfy(\.isWhitespace) else { return fallback }
            return name
        }
        self.jump = label(jump, "bottom button")
        self.action = label(action, "right trigger")
        self.retry = label(retry, "top button")
        self.face = label(face, "left face button")
    }
}

enum WalkControl: Equatable {
    case touch, keyboard, gamepad(PadButtons), watching
    static let controller = Self.gamepad(PadButtons())
    private static let keys = PadButtons(jump: "Space", action: "F", retry: "R")

    var buttons: PadButtons? {
        switch self {
        case .touch, .watching: nil
        case .keyboard: Self.keys
        case .gamepad(let pad): pad
        }
    }

    var movement: String? {
        switch self {
        case .touch, .watching: nil
        case .keyboard: "WASD"
        case .gamepad: "Left stick"
        }
    }

    var instruction: String {
        switch self {
        case .touch: "Drag Move toward the bell"
        case .keyboard: "Use WASD to reach the bell"
        case .gamepad: "Left stick toward the bell"
        case .watching: "Walk to the bell"
        }
    }

    var theaterHint: String? {
        switch self {
        case .touch, .watching: nil
        case .keyboard: "Space Play/Pause  ·  J/L ±1s  ·  R Last jump  ·  F Play here"
        case .gamepad(let pad): "D-pad ←/→ ±1s  ·  \(pad.retry) Last jump  ·  \(pad.face) Play here"
        }
    }
}

extension Flight {
    /// A local action owns the button until the pilot leaves or finishes it.
    /// Cycling an invisible selection here would change the next field in flight.
    var switchableTool: GravityTool? {
        switch objective {
        case .pearl, .latch, .resonance, .trial: nil
        default: tool
        }
    }

    var firstWalk: Bool {
        ground == .frost && goal == .frost && encores == 0 && countermelody == nil
            && discoveryAge >= 2.45 && objective == .beacon
    }

    /// The embedded Mac player has a Jump button and keyboard controls. Only
    /// the touch layout has a second button named Pull, Flip or Ring.
    func controlPrompt(keyboard: Bool, trial: TrialPresentation?,
                       walk: WalkControl = .touch) -> (action: String, text: String) {
        let input: WalkControl = keyboard && walk == .touch ? .keyboard : walk
        let keys = input.buttons
        let field = (trial?.tool ?? tool).rawValue.capitalized
        if discoveryAge < 2 { return (field, hint) }
        if canLaunch && jumpHeld, let keys { return (field, "Release \(keys.jump), then jump") }
        if recoveryHint != nil { return (field, hint) }
        if orbiting != nil {
            if case .gamepad = input { return (field, "Pull left stick back to land") }
            return (field, input == .keyboard ? "Hold S to land" : hint)
        }
        let target = objective
        if drifting || target == .recover {
            if case .gamepad(let pad) = input { return (field, "Press \(pad.retry) to retry") }
            return (field, hint)
        }
        switch target {
        case .launch:
            if case .gamepad(let pad) = input { return (field, hint + " · " + pad.jump) }
            return (field, hint)
        case .sling:
            if case .gamepad(let pad) = input { return (field, "Swing past Eclipse · " + pad.jump) }
            return (field, hint)
        case .beacon:
            if firstWalk { return (field, input.instruction) }
            return (field, input.movement.map { "\($0) to the beacon" } ?? hint)
        case .cave:
            return (field, input.movement.map { "\($0) into the glowing arch" } ?? hint)
        case .ceiling:
            return (field, input.movement.map { "\($0) to the ceiling bell" } ?? hint)
        case .trial:
            guard let trial else { return (field, hint) }
            let press = input == .watching ? "Use" : keys == nil ? "Tap" : "Press"
            return (field, trial.cue.text(tool: keys?.action ?? field, jump: keys?.jump,
                                          retry: keys?.retry, press: press))
        case .pearl:
            if input == .watching { return ("Pull", "Pull in the pearl") }
            if case .gamepad(let pad) = input { return ("Pull", "Hold \(pad.action) for the pearl") }
            return ("Pull", "Hold \(keys?.action ?? "Pull") to catch the pearl")
        case .latch:
            if input == .watching { return ("Flip", "Flip onto the ceiling") }
            if case .gamepad(let pad) = input { return ("Flip", "Press \(pad.action) to flip") }
            return ("Flip", input == .keyboard ? "Press F to walk the ceiling" : "Tap Flip to walk the ceiling")
        case .drop:
            return (field, keys.map { "Press \($0.jump) to drop" } ?? hint)
        case .resonance:
            if actionLock, let keys { return ("Ring", "Release \(keys.action)") }
            guard chimeReady && !actionLock else { return ("Ring", hint) }
            if input == .watching { return ("Ring", "Ring the bell now") }
            return ("Ring", keys.map { "Press \($0.action) to ring now" } ?? "Tap Ring now")
        default:
            return (field, hint)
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
    private var centerMove = false
    private var centerLook = false
    private var usesFaceButton = false
    private var jumpButton = Button()
    private var actionButton = Button()
    private var checkpoint = false
    private var padRetry = false
    private var tool: GravityTool?
    private var commands: [OrbitCommand] = []
    private(set) var inTheater = false
    private var inMenu: Bool
    private var dragTurn: Float = 0
    private enum Approach { case waiting, walking(Float), manual }
    private var approach = Approach.waiting
    private(set) var walkControl = WalkControl.touch
    private(set) var pitch: Float = 0
    private var moving = false
    private var draggingLook = false
    private var returningPitch = false
    private var releasedLook: (pitch: Float, ticks: Int)?
    let devices = OrbitDevices()

    init(menu: Bool = false) { inMenu = menu }

    func resetView() { pitch = 0; dragTurn = 0; releasedLook = nil }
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
    func look(by delta: SIMD2<Float>, dragging: Bool = false) {
        guard delta.x.isFinite, delta.y.isFinite else { return }
        releasedLook = nil
        draggingLook = dragging
        if delta != .zero {
            usedTouchControls()
            approach = .manual
            returningPitch = false
        }
        dragTurn = min(0.38, max(-0.38, dragTurn + delta.x * 0.005))
        adjustPitch(delta.y * 0.004)
    }

    func endLook() {
        if draggingLook && abs(pitch) > 0.5 { releasedLook = (pitch, 0) }
        draggingLook = false
    }

    /// Each gesture can end independently. A held key or a steady gamepad
    /// axis may not send another event until it changes.
    enum Pointer { case move, look, gravity, secondary }

    func release(_ pointer: Pointer) {
        switch pointer {
        case .move: setMove(.zero)
        case .look: endLook()
        case .gravity: setAction(false)
        case .secondary: key("MouseRight", down: false)
        }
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

    func changeStage(theater: Bool, menu: Bool = false) {
        releaseAll()
        inTheater = theater
        inMenu = menu
    }

    /// A button or stick may have moved in another app since our last
    /// poll. Re-arm each control separately after observing it at rest.
    func loseFocus() {
        releaseAll()
        suppressed = .max
        centerMove = true
        centerLook = true
    }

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
        padRetry = false
        tool = nil
        commands.removeAll(keepingCapacity: true)
        dragTurn = 0
        moving = false
        draggingLook = false
        returningPitch = false
        releasedLook = nil
    }

    /// Physical KeyboardEvent.code names on all platforms, plus MouseRight.
    func key(_ code: String, down: Bool) {
        if !down {
            keys.remove(code)
            if !inTheater { updateButtons() }
            return
        }
        guard keys.insert(code).inserted else { return }
        walkControl = .keyboard
        if inTheater {
            switch code {
            case "Space": enqueue(.playPause)
            case "KeyJ": enqueue(.seek(-Flight.tickRate))
            case "KeyL": enqueue(.seek(Flight.tickRate))
            case "KeyR": enqueue(.lastJump)
            case "KeyF": enqueue(.playHere)
            case "KeyP": enqueue(.pause)
            case "KeyT": enqueue(.theater)
            case "Escape": enqueue(.back)
            default: break
            }
            return
        }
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
    func gamepad(left: SIMD2<Float>, right: SIMD2<Float>, buttons: UInt32,
                 labels: @autoclosure () -> PadButtons = PadButtons()) {
        // Idle polls and a held axis must not take the hint back from a tap.
        let wasIdle = padMove == .zero && padLook == .zero
        padMove = Self.stick([left.x, -left.y], deadZone: 0.16)
        padLook = Self.stick(right, deadZone: 0.14)
        if centerMove { centerMove = padMove != .zero; padMove = .zero }
        if centerLook { centerLook = padLook != .zero; padLook = .zero }
        suppressed &= buttons
        let active = buttons & ~suppressed
        let pressed = active & ~self.buttons
        let actionChanged = active & Self.actionMask != 0 && (active ^ self.buttons) & Self.actionMask != 0
        if pressed != 0 || actionChanged || (wasIdle && (padMove != .zero || padLook != .zero)) {
            var pad = labels()
            // Keep the chosen tool button through a walk to the next bell.
            if !inTheater && !inMenu && actionChanged { usesFaceButton = active & (1 << 2) != 0 }
            if usesFaceButton { pad.action = pad.face }
            walkControl = .gamepad(pad)
        }
        self.buttons = active
        if inTheater || inMenu {
            if pressed & (1 << 1) != 0 { enqueue(.back) }
            else if pressed & (1 << 8) != 0 { enqueue(.theater) }
            else if pressed & (1 << 9) != 0 { enqueue(.pause) }
            else if inMenu {
                if pressed & ((1 << 12) | (1 << 14)) != 0 { enqueue(.navigate(-1)) }
                else if pressed & ((1 << 13) | (1 << 15)) != 0 { enqueue(.navigate(1)) }
                else if pressed & 1 != 0 { enqueue(.confirm) }
            } else if pressed & (1 << 2) != 0 { enqueue(.playHere) }
            else if pressed & (1 << 3) != 0 { enqueue(.lastJump) }
            else if pressed & 1 != 0 { enqueue(.playPause) }
            else if pressed & (1 << 14) != 0 { enqueue(.seek(-Flight.tickRate)) }
            else if pressed & (1 << 15) != 0 { enqueue(.seek(Flight.tickRate)) }
            return
        }
        updateButtons()
        if pressed & 1 != 0 { enqueue(.confirm) }
        if pressed & (1 << 1) != 0 { enqueue(.back) }
        if pressed & (1 << 3) != 0 { padRetry = true }
        if pressed & (1 << 8) != 0 { enqueue(.theater) }
        if pressed & (1 << 9) != 0 { enqueue(.pause) }
        if pressed & (1 << 12) != 0 { select(.attract) }
        if pressed & (1 << 15) != 0 { select(.repel) }
        if pressed & (1 << 13) != 0 { select(.anchor) }
        if pressed & (1 << 14) != 0 { select(.tether) }
    }

    func nextCommand(exporting: Bool = false) -> OrbitCommand? {
        if exporting {
            // Don't replay queued edits after the export panel closes.
            defer { commands.removeAll(keepingCapacity: true) }
            return commands.contains(.back) ? .back : nil
        }
        return commands.isEmpty ? nil : commands.removeFirst()
    }

    /// Theater moves the camera per display frame. Never sample the
    /// pilot's jump buffer or accumulate replay pitch in the live view.
    var theaterCamera: (move: SIMD2<Float>, look: SIMD2<Float>) {
        func axis(_ positive: String, _ negative: String) -> Float {
            (keys.contains(positive) ? 1 : 0) - (keys.contains(negative) ? 1 : 0)
        }
        let move = SIMD2(axis("KeyD", "KeyA"), axis("KeyW", "KeyS"))
        let look = SIMD2(axis("ArrowRight", "ArrowLeft"), axis("ArrowDown", "ArrowUp"))
        return (Self.stick(move + padMove, deadZone: 0), Self.stick(look + padLook, deadZone: 0))
    }

    func sample(for flight: Flight? = nil, allowPadRetry: Bool = true) -> FlightInput {
        // Watch samples without a live flight. Consume the edge there too
        // so it cannot reset the pilot when control returns.
        if padRetry, allowPadRetry, let flight,
           flight.objective == .recover || flight.drifting || flight.trialWorld != nil {
            checkpoint = true
        }
        padRetry = false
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
        if checkpoint { resetView() }
        // A takeover can start on the guide's jump or a locked device.
        let jump = jumpButton.sample(initiallyHeld: flight?.jumpHeld == true, reset: checkpoint)
        let action = actionButton.sample(initiallyHeld: flight?.actionLock == true, reset: checkpoint)
        var input = FlightInput(move: move, turn: turn, jump: jump, action: action, reset: checkpoint, tool: tool)
        if let flight {
            followMovement(input, in: flight)
            input.move = walk(input, in: flight)
        }
        checkpoint = false
        tool = nil
        return input
    }

    // A fresh move or jump restores the horizon after a long swipe.
    // Looking again during the walk always takes control.
    private func followMovement(_ input: FlightInput, in flight: Flight) {
        let walking = input.move != .zero
        if draggingLook || input.turn != 0 || padLook != .zero || input.reset {
            returningPitch = false
        } else if (walking && !moving) || (input.jump && !flight.jumpHeld) {
            returningPitch = returningPitch || releasedLook != nil || abs(pitch) > 0.32
        }
        moving = walking
        if returningPitch {
            pitch *= 1 - 7 * Flight.dt
            if abs(pitch) < 0.01 { pitch = 0; returningPitch = false }
        }

        // On the first walk a swipe can hide both the pilot and the bell.
        // End exactly level. PortraitPass treats any remaining tilt as
        // a request to keep manual control over Eclipse.
        guard let look = releasedLook else { return }
        guard !walking, !input.jump, padLook == .zero, flight.firstWalk else {
            releasedLook = nil
            return
        }
        guard input.turn == 0 else { return }
        let ticks = look.ticks + 1
        let ease = Flight.smooth((Float(ticks) * Flight.dt - 0.65) / 0.7)
        pitch = look.pitch * (1 - ease)
        releasedLook = ease < 1 ? (look.pitch, ticks) : nil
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
