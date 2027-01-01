import Foundation
import Isomer
#if os(WASI)
import IsomerMetalWeb
#endif
import Metal
import Observation

struct HUD: Equatable {
    var phase: Ride.Phase = .ready
    var distance = 0, points = 0, gems = 0, speed = 0, boost = 45, falls = 0, best = 0
    var pending = 0, tenths = 0
    var banner = "", medal = ""
    init(_ r: Ride) {
        phase = r.phase
        medal = r.medal
        distance = Int(r.s)
        points = r.score
        gems = r.gems
        speed = Int(r.speed * 3.6)
        boost = Int(r.boost * 100)
        pending = r.pending
        tenths = Int(r.elapsed * 10)
        falls = r.falls
        best = r.best
        banner = r.toastTime > 0 ? r.toast : ""
    }
}
@MainActor @Observable final class SnowRun {
    @ObservationIgnored private var gpu: SnowRenderer?
    @ObservationIgnored private var ride = Ride()
    @ObservationIgnored private var held = Set<String>()
    @ObservationIgnored private var presses = Set<String>()
    @ObservationIgnored private var last: Double = 0
    @ObservationIgnored private var budget: Double = 0
    @ObservationIgnored private var update: Double = 0
    @ObservationIgnored private let sound = SoundBank()
    var pad = TouchPad()
    var hud = HUD(Ride())
    var fault = ""
    var muted = false

    private(set) var deviceLost = false

    func reloadGraphics() {
        // Remount only the game's MetalView. The project and ride stay in memory.
        deviceLost = false
    }

    #if os(WASI)
    @ObservationIgnored private var observation: WebMetalDeviceObservation?

    private func observe(_ device: any MTLDevice) {
        observation?.cancel()
        observation = WebMetalDeviceObservation(device: device) { [weak self] event in
            // Switching to the source browser also disconnects the old canvas.
            guard case .deviceLost = event, let self else { return }
            self.pause()
            self.gpu = nil
            self.deviceLost = true
        }
    }
    #endif

    func toggle() {
        switch ride.phase {
        case .riding: ride.phase = .paused
        case .paused: ride.phase = .riding
        default: ride.start()
        }
        clearInput()
        hud = HUD(ride)
    }

    func pause() {
        if ride.phase == .riding { toggle() }
        clearInput()
    }

    func reset() {
        ride.phase = .ready
        toggle()
    }

    func clearInput() {
        pad = TouchPad()
        held.removeAll()
        presses.removeAll()
        budget = 0
        last = ProcessInfo.processInfo.systemUptime
    }

    func touch(_ point: CGPoint?, steering: Bool, layout: PadLayout) {
        guard ride.phase == .riding else { return }
        if steering {
            pad.steer(to: point, in: layout)
        } else if let button = pad.press(point, in: layout) {
            presses.insert(button)
        }
    }

    func key(_ code: String, down: Bool) {
        if down {
            if held.insert(code).inserted { presses.insert(code) }
        } else {
            held.remove(code)
        }
    }

    func draw(_ frame: MetalViewFrame) throws {
        guard fault.isEmpty, !deviceLost else { return }
        if gpu == nil || gpu?.device !== frame.device || gpu?.format != frame.texture.pixelFormat {
            #if os(WASI)
            observe(frame.device)
            // An already lost device delivers the callback synchronously.
            guard !deviceLost else { return }
            #endif
            gpu = try SnowRenderer(frame)
        }
        #if os(WASI)
        if let events = profiles?.snowEvents(), !events.isEmpty {
            for event in events.split(separator: " ") {
                if event == "pause" { pause() }
                else { key(String(event.dropFirst()), down: event.first == "+") }
            }
        }
        #endif
        let edges = presses
        presses.removeAll()
        if edges.contains("KeyP") { toggle() }
        if edges.contains("KeyR") { reset() }
        let time = ProcessInfo.processInfo.systemUptime
        let lastRide = ride
        if ride.phase == .riding {
            budget += min(0.1, max(0, time - last))
            let left = held.contains("ArrowLeft") || held.contains("KeyA")
            let right = held.contains("ArrowRight") || held.contains("KeyD")
            let steer: Float = left == right ? pad.steer : left ? -1 : 1
            let charge =
                pad.boost || held.contains("KeyW")
                || held.contains("ArrowUp")
            let brake = pad.brake || held.contains("KeyS") || held.contains("ArrowDown")
            let trick: Move? =
                edges.contains("KeyJ")
                ? .spin : edges.contains("KeyK") ? .grab : edges.contains("KeyL") ? .backflip : nil
            let jump = edges.contains("Space")
            if trick != nil || jump { budget = max(budget, 1.0 / 120) }
            var first = true
            while budget >= 1.0 / 120 {
                ride.tick(
                    steer: steer, jump: first && jump, brake: brake, charge: charge, trick: first ? trick : nil)
                budget -= 1.0 / 120
                first = false
            }
        }
        if !muted && ride.phase == .riding { sound.playChanges(lastRide, ride) }
        last = time
        if ride.phase != .riding && pad != TouchPad() { pad = TouchPad() }
        if time - update > 0.075 || ride.phase != hud.phase {
            let next = HUD(ride)
            if hud != next { hud = next }
            update = time
        }
        try gpu?.draw(frame, ride, ride.phase == .ready ? Float(time.truncatingRemainder(dividingBy: 1000)) : ride.elapsed)
    }
}
