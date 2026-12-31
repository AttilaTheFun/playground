import Foundation
import ShakerGeometry

struct FlightInput: Codable, Equatable, Sendable {
    /// Camera-relative right and forward. Positive turn looks right.
    var move: SIMD2<Float> = .zero
    var turn: Float = 0
    var jump = false
    var action = false
    var reset = false
    var tool: GravityTool? = nil
    var encore = false
    var tune: FlightTuning? = nil
    /// Additional forward speed in metres per second for this jump.
    var boost: Float? = nil
    /// An explicit mid-flight impulse replaces jump buffering for this press.
    var airImpulse: Float? = nil
    var countermelody: Bool? = nil
    /// Saved overtones accompany the first input of a new journey.
    var overtones: UInt8? = nil
    var listen: Bool? = nil
}

struct Flight: Codable, Equatable, Sendable {
    static let dt: Float = 1 / 120
    private(set) var tick: Int = 0
    var time: Float { Float(tick) * Self.dt }
    private(set) var localTime: Float = 0
    private var localRounding: Float = 0
    private(set) var timeScale: Float = 1
    var planets = FlightPlanet.system
    var position = Vector3(0, 9, 0)
    var velocity = FlightPlanet.system[0].velocity
    var up = Vector3(0, 1, 0)
    var forward = Vector3(0, 0, -1)
    var normal = Vector3(0, 1, 0)
    var ground: PlanetID? = .meadow
    var goal: PlanetID = .frost
    var lit: Set<PlanetID> = [.meadow]
    var secrets: Set<PlanetID> = []
    var trail: OvertoneTrail?
    var lastDiscovery: PlanetID?
    var discoveryAge: Float = 10
    var won = false
    var encores = 0
    var countermelody: Countermelody?
    var dawn: Float = 0
    var dawnTicks = 0
    /// Meadow-local heading on the first visible frame of dawn.
    var dawnForward: Vector3?
    var closestApproach: Float = 100
    var failures: Int = 0
    var lastLoss: FlightLoss?
    var recoveryAge: Float = 10
    var orbiting: PlanetID?
    private var orbitGrace: Float = 0
    private var launchWorld: PlanetID?
    var airTime: Float = 0
    var drifting: Bool { airTime > max(4, flightDuration + 1) && orbiting == nil }
    var landingAge: Float = 10
    var walkDistance: Float = 0
    var walkSpeed = FlightTuning.Property.walkSpeed.initial()
    var jumpSpeed = FlightTuning.Property.jumpSpeed.initial()
    var steering = FlightTuning.Property.steering.initial()
    var speed: Float { ground == nil ? velocity.length : strip?.speed ?? stride.length }
    var destination: Vector3 { planet(goal).beacon }
    var pearlCharge: Float = 0
    var strip: EmberStrip?
    var emberBell = false
    var chimeSynced = false
    private(set) var chimeSustainUntil: Int?
    var actionLock = false
    var tool: GravityTool = .attract
    var toolPower = FlightTuning.Property.toolPower.initial()
    var energy: Float = 1
    var toolTarget: Vector3?
    var toolAcceleration = Vector3.zero
    var tetherLength: Float?
    var right: Vector3 { cross(forward, up).normalized(or: [1, 0, 0]) }
    var checkpoint: PlanetID = .meadow
    var guided: Bool { ground == nil && flightDuration > 0 }
    var jumpHeld: Bool { previous.jump }
    /// The tick just before the press that actually launched the pilot.
    /// It follows the same snapshots as the flight, including when a branch
    /// starts before takeoff or a buffered press spans a checkpoint.
    private(set) var lastJumpTick: Int?
    private var flightDuration: Float = 0
    private var arrivalUp = Vector3(0, 1, 0)
    private var departureUp = Vector3(0, 1, 0)
    private static let jumpBuffer = 15
    private var bufferedJump: Int = 0
    private var bufferedBoost: Float = 0
    /// Remaining time in the automatic look toward our next destination.
    /// The paper bird uses this clock so a seek restores its position.
    private(set) var revealTime: Float = 0
    private var stride = Vector3.zero
    private var previous = FlightInput()

    func planet(_ id: PlanetID) -> FlightPlanet { planets[id.rawValue] }

    func gravity(at point: Vector3) -> Vector3 {
        planets.reduce(Vector3.zero) { $0 + $1.acceleration(at: point) }
    }

    mutating func step(_ sample: FlightInput) {
        let input = sample.sanitized
        if let listen = input.listen, listen != previous.listen {
            if listen, let id = clueWorld {
                self.listen(on: id)
                revealTime = 2
            } else if !listen && trail != nil {
                trail = nil
                revealTime = 2
            }
        }
        if let mask = input.overtones, tick == 0 || won &&
            (input.encore && !previous.encore || input.countermelody == true && previous.countermelody != true) {
            secrets.formUnion(Self.notes(in: mask))
        }
        if let tuning = input.tune, tuning != previous.tune { apply(tuning) }
        let pressed = input.action && !previous.action
        if pressed { actionLock = false }
        let grab = pressed ? latchPoint : nil
        let pulse = pressed && chimeReady
        if !input.reset && (pressed || input.jump && !previous.jump) &&
            catchPulse(tap: pressed, jump: input.jump && !previous.jump) {
            revealTime = 2
        }
        timeScale = bubbles.reduce(Float(1)) { min($0, $1.rate(at: position)) }
        let dt = Self.dt * timeScale
        tick += 1
        // Carry the part lost to Float rounding into the next tick. Long
        // sessions must not drift away from the score outside a bubble.
        let delta = dt - localRounding
        let elapsed = localTime + delta
        localRounding = (elapsed - localTime) - delta
        localTime = elapsed
        if won {
            dawnTicks += 1
            dawn = min(1, dawn + Self.dt / 5)
        }
        landingAge += dt
        recoveryAge += Self.dt
        let old = ground.map(planet)
        let before = position + up * 0.72
        let offered = input.jump && !previous.jump && canLaunch
        for index in planets.indices { planets[index].advance(Self.dt) }
        defer { previous = input }
        if input.countermelody == true && previous.countermelody != true && (won || tick == 1) {
            beginRoute(expert: true)
            actionLock = input.action
            return
        }
        if won && input.encore && !previous.encore { encore(); return }
        if input.reset && !previous.reset { respawn(); return }
        if input.jump && !previous.jump {
            if ground == nil, !inverted, let impulse = input.airImpulse, impulse != 0 {
                velocity += forward * impulse
                bufferedJump = 0
                bufferedBoost = 0
            } else {
                bufferedJump = Self.jumpBuffer
                bufferedBoost = input.boost ?? 0
            }
        }
        bufferedJump = max(0, bufferedJump - 1)
        let yaw = -input.turn * 2.8 * Self.dt
        forward = Quaternion(axis: up, radians: yaw).rotate(forward)
        let stick = input.move / max(1, (input.move.x * input.move.x + input.move.y * input.move.y).squareRoot())
        let wasInverted = inverted
        if pressed, let start = latchPoint ?? grab {
            strip = start
            ground = nil
            stride = .zero
            airTime = 0
            flightDuration = 0
            revealTime = 2.8
            release()
        }
        if inverted {
            let expert = trialWorld == .ember
            if !expert || !swing(input, dt: dt) {
                let drop = wasInverted && (bufferedJump > 0 || (pressed && (!expert || emberBell)))
                if drop && bufferedJump > 0 { rememberJump() }
                rideStrip(stick, dt: dt, drop: drop, assist: abs(input.turn) < 0.05)
            }
            bufferedJump = 0
            actionLock = input.action
        } else {
            move(input, on: old, stick: stick, pulse: pulse || (pressed && chimeReady), offered: offered, dt: dt)
        }
        if let trial = trialWorld {
            checkTrial(from: before)
            if trialWorld == nil && trial == checkpoint { revealTime = 2 }
        }
        if canLightBeacon { lightBeacon() }
        // Allow time to release the stick and tap Ring, even on a wave's
        // trailing edge. A longer wave keeps its full natural window.
        if !chimeReady { chimeSustainUntil = nil }
        else if chimeSustainUntil == nil { chimeSustainUntil = tick + 80 }
        listenForOvertones()
        if input.listen != false && followTrail(from: before) { revealTime = 2 }
        align(Self.dt)
        look(input, stick: stick)
        if won && dawnTicks == 0 { dawnForward = planet(.meadow).rotation.inverse.rotate(forward) }
    }

    private mutating func move(_ input: FlightInput, on old: FlightPlanet?, stick: SIMD2<Float>,
                               pulse: Bool, offered: Bool, dt: Float) {
        let interacting = interact(input, pulse: pulse, dt: dt)
        if interacting && trialWorld != nil && (input.action || toolTarget != nil) { bufferedJump = 0 }
        if !interacting { operate(input, dt: dt) }
        if let old {
            let holding = (interacting && trialWorld != .tide || tool == .anchor) && toolTarget != nil
            if holding { stride = .zero }
            walk(on: old, stick: holding ? .zero : stick, dt: dt, assist: abs(input.turn) < 0.05)
            if bufferedJump > 0 { launch(offered: offered) }
            else if dot(toolAcceleration + gravity(at: position), normal) > 0.1 {
                launchWorld = ground
                ground = nil
                airTime = 0
                flightDuration = 0
                fly(stick: stick, dt: dt)
            }
        } else {
            fly(stick: stick, dt: dt)
        }
    }

    private mutating func look(_ input: FlightInput, stick: SIMD2<Float>) {
        let orbitLook = orbiting != nil && abs(stick.x) + abs(stick.y) < 0.12
        if (guided && checkpoint == .chime || orbitLook) && abs(input.turn) < 0.05 {
            let along = velocity - (orbiting.map { planet($0).velocity } ?? .zero)
            let angle = atan2(dot(along, right), dot(along, forward))
            let yaw = min(2.1, max(-2.1, angle * 5)) * Self.dt
            forward = Quaternion(axis: up, radians: -yaw).rotate(forward)
        }
        if revealTime > 0 {
            revealTime -= Self.dt
            if abs(input.turn) > 0.05 || (ground == nil && !inverted) { revealTime = 0 }
            else if abs(stick.x) + abs(stick.y) < 0.12 {
                let offset = objectiveTarget - position
                let angle = atan2(dot(offset, right), dot(offset, forward))
                forward = Quaternion(axis: up, radians: -min(1.8, max(-1.8, angle * 4)) * Self.dt).rotate(forward)
            }
        }
    }

    private mutating func walk(on old: FlightPlanet, stick: SIMD2<Float>, dt: Float, assist: Bool) {
        let world = planet(old.id)
        let turn = world.rotation * old.rotation.inverse
        normal = turn.rotate((position - old.center).normalized(or: normal))
        if trialWorld == .meadow { forward = turn.rotate(forward) }
        stride = turn.rotate(stride)
        var ahead = Quaternion(from: up, to: normal).rotate(forward)
        // A little traction in the direction of the first glint helps a
        // held forward gesture. Deliberate lateral input always wins.
        if assist && ground == goal && goal == .frost && stick.y > 0 && abs(stick.x) < 0.1 {
            let north = (Vector3(0, 1, 0) - normal * normal.y).normalized()
            let alignment = dot(north, ahead)
            if alignment > 0.72 {
                let weight = 1 + 2 * Self.smooth((0.91 - alignment) / 0.18)
                ahead = (ahead + north * weight).normalized(or: ahead)
            }
        }
        let wish = ahead * stick.y + cross(ahead, normal) * stick.x
        // A little drag near an unplayed voice leaves time to read the
        // prompt. A held stick can still carry the pilot through it.
        let pace: Float
        switch objective {
        case .pearl, .latch, .resonance: pace = min(walkSpeed, 1.1)
        case .trial where trialWorld == .ember && latchPoint != nil: pace = min(walkSpeed, 1.1)
        case .trial where trialWorld == .chime && countermelody?.pulse.touching(self) == true:
            pace = min(walkSpeed, 1.8)
        default: pace = walkSpeed
        }
        if trialWorld == .frost && world.id == .frost && toolTarget == nil {
            let onPlate = countermelody?.ice.touching(self) == true
            let delta = wish * (onPlate ? min(pace, 1.8) : pace) - stride
            let traction: Float = wish.lengthSquared <= 0.01 ? 2.6 : onPlate ? 19 : 12
            stride += delta.normalized() * min(delta.length, traction * dt)
            stride += iceWind(on: world) * dt
            if stride.length > 7 { stride = stride.normalized() * 7 }
        } else {
            let delta = wish * pace - stride
            stride += delta.normalized() * min(delta.length, 28 * dt)
        }
        walkDistance += stride.length * dt
        let arc = Quaternion(axis: cross(normal, stride), radians: stride.length * dt / world.radius)
        normal = arc.rotate(normal).normalized(or: normal)
        stride = arc.rotate(stride)
        if world.id == .ember,
           let hit = FlightArch.contact(from: old.rotation.inverse.rotate(position - old.center),
                                        to: world.rotation.inverse.rotate(normal * world.radius),
                                        up: .zero, radius: world.radius, airborne: false) {
            normal = world.rotation.rotate(hit.point).normalized(or: normal)
            let slide = cross(normal, world.rotation.rotate(hit.normal)).normalized()
            stride = slide * dot(stride, slide)
        }
        position = world.center + normal * world.radius
        velocity = world.surfaceVelocity(at: position) + stride
    }

    private mutating func rememberJump() {
        // The flight tick has already advanced and the buffer counted down
        // for this step. A fresh press therefore seeks back exactly one tick.
        lastJumpTick = tick - (Self.jumpBuffer - bufferedJump)
    }

    private mutating func launch(offered: Bool) {
        rememberJump()
        bufferedJump = 0
        flightDuration = 0
        // Honour a press on the outer edge even if walking this tick
        // carries the explorer just beyond the beacon.
        if offered || canLaunch {
            let route = objectiveTarget - position
            let toward = (route - normal * dot(route, normal)).normalized()
            let braking = max(0, -dot(stride, toward)) * 0.26
            let inherited = velocity - stride * 0.74 + toward * braking
            var path = goal == .eclipse ? sling(inherited: inherited) : departure(inherited: inherited)
            if checkpoint == .ember { path = clearArch(path, inheriting: inherited) }
            if goal == .eclipse { closestApproach = 100 }
            let takeoff = path.velocity + inherited
            if dot(takeoff, normal) > 0.7 {
                velocity = takeoff + normal * (jumpSpeed - 5.2)
                flightDuration = path.duration
                departureUp = normal
                arrivalUp = path.normal
            } else {
                velocity += normal * jumpSpeed
            }
        } else {
            velocity += normal * jumpSpeed
        }
        velocity += forward * bufferedBoost
        bufferedBoost = 0
        launchWorld = ground
        ground = nil
        airTime = 0
        if checkpoint == .chime && guided && countermelody != nil {
            let bend = EclipseTrial(from: self)
            countermelody?.bend = bend
            countermelody?.elapsed = 0
            tool = .repel
        }
    }

    private mutating func fly(stick: SIMD2<Float>, dt: Float) {
        airTime += dt
        let flyby = checkpoint == .chime && guided
        var ahead = forward
        // Keep a held forward gesture aimed into the approaching field.
        // Strafing or turning away still lets the pilot miss the landing.
        if guided && !flyby && stick.y > 0 {
            let approach = (planet(goal).center - position).normalized(or: forward)
            if dot(approach, forward) > 0.35 { ahead = forward * 0.2 + approach * 0.8 }
        }
        let delicate = flyby || (checkpoint == .ember && guided && stick.y > 0)
        var control = ahead * stick.y * (delicate ? 0.2 : guided ? 1.6 : 3.5)
            + right * stick.x * (flyby ? 1.35 : 3.5)
        if trialWorld == .meadow { control = springSteering(control) }
        let field = control * (steering / 3.5) + toolAcceleration
        if let bend = countermelody?.bend, bend.far.active {
            countermelody?.bend?.impulse += dot(field, bend.outward) * dt
        }
        let acceleration = gravity(at: position) + field
        let before = position
        position += velocity * dt + acceleration * (0.5 * dt * dt)
        velocity += (acceleration + gravity(at: position) + field) * (0.5 * dt)
        deflectArch(from: before)
        for world in planets {
            let offset = position - world.center
            if offset.length > world.radius { continue }
            if world.id == .eclipse || flyby && !(world.id == .meadow && goal == .meadow) {
                recover(world.id == .eclipse ? .eclipse : .missedFlyby)
                return
            }
            normal = offset.normalized(or: up)
            position = world.center + normal * world.radius
            let surface = world.surfaceVelocity(at: position)
            let relative = velocity - surface
            stride = (relative - normal * dot(normal, relative)) * 0.22
            velocity = surface + stride
            ground = world.id
            launchWorld = nil
            orbiting = nil
            orbitGrace = 0
            if (ground == goal && (goal == .meadow || goal == .ember)) || trialWorld == .ember { revealTime = 2 }
            landingAge = 0
            airTime = 0
            return
        }
        if goal == .eclipse && checkpoint == .chime {
            let hole = planet(.eclipse)
            closestApproach = min(closestApproach, eclipseDistance)
            if eclipseDistance < hole.radius + 4.5 && dot(position - hole.center, velocity - hole.velocity) > 0 {
                if countermelody == nil { lit.insert(.eclipse) }
                goal = .meadow
            }
        }
        if airTime > 1 && (!guided || airTime > flightDuration + 0.8) {
            if let id = localOrbit() {
                orbiting = id
                orbitGrace = 3
                flightDuration = 0
            } else {
                // Give the player time to brake and reach the surface.
                orbitGrace = max(0, orbitGrace - dt)
                if orbitGrace <= 0 { orbiting = nil }
            }
        }
        if let id = orbiting {
            normal = (position - planet(id).center).normalized(or: up)
        } else if guided {
            let progress = Self.smooth((airTime / flightDuration - 0.48) / 0.58)
            normal = (departureUp * (1 - progress) + arrivalUp * progress).normalized(or: up)
        } else if let id = launchWorld {
            // Follow the local horizon on an ordinary hop. Tangent input
            // can build orbital speed without also pushing the pilot away.
            let body = planet(id)
            let offset = position - body.center
            if offset.length < body.radius * 2.5 { normal = offset.normalized(or: up) }
        }
        if airTime > 8 && orbiting == nil { recover(.drift) }
    }

    private mutating func align(_ dt: Float) {
        let angle = acos(min(1, max(-1, dot(up, normal))))
        let axis = angle > 2.92 ? forward : cross(up, normal).normalized(or: right)
        let next = angle < 0.0005 ? normal :
            Quaternion(axis: axis, radians: min(2.7 * dt, angle * 13 * dt)).rotate(up).normalized(or: normal)
        let carried = Quaternion(from: up, to: next).rotate(forward)
        forward = (carried - next * dot(carried, next)).normalized(or: forward)
        up = next
    }

    private mutating func lightBeacon() {
        checkpoint = goal
        revealTime = 2
        switch goal {
        case .meadow: won = true
        case .frost: goal = .tide
        case .tide: goal = .ember
        case .ember: goal = .chime
        case .chime: goal = .eclipse
        case .eclipse: goal = .meadow
        }
        if trialWorld == nil {
            lit.insert(checkpoint)
        } else {
            resetTrial(retrying: false)
        }
    }

    /// Begin another trip without losing the hidden overtones or rewinding
    /// the planet clocks. Only an explicit player request starts an encore.
    mutating func encore() {
        guard won else { return }
        beginRoute(expert: false)
    }

    private mutating func beginRoute(expert: Bool) {
        encores += 1
        won = false
        dawn = 0
        dawnTicks = 0
        dawnForward = nil
        lit = [.meadow]
        checkpoint = .meadow
        goal = .frost
        pearlCharge = 0
        emberBell = false
        chimeSynced = false
        closestApproach = 100
        countermelody = expert ? Countermelody() : nil
        respawn(retrying: false)
    }

    mutating func recover(_ reason: FlightLoss) {
        failures += 1
        respawn()
        lastLoss = reason
        recoveryAge = 0
    }

    private mutating func respawn(retrying: Bool = true) {
        trail = nil
        chimeSustainUntil = nil
        orbiting = nil
        launchWorld = nil
        orbitGrace = 0
        lastLoss = nil
        recoveryAge = 10
        if checkpoint == .chime {
            if countermelody?.bend != nil {
                countermelody?.retries += 1
                countermelody?.cleared.remove(.eclipse)
                countermelody?.bend = nil
            }
            lit.remove(.eclipse)
            goal = .eclipse
        }
        release()
        strip = nil
        if pearlCharge < 1 { pearlCharge = 0 }
        actionLock = true
        energy = 1
        bufferedJump = 0
        bufferedBoost = 0
        revealTime = 0
        let world = planet(checkpoint)
        position = world.beacon
        normal = [0, 1, 0]
        up = normal
        let toGoal = destination - position
        forward = Vector3(toGoal.x, 0, toGoal.z).normalized(or: [0, 0, -1])
        velocity = world.surfaceVelocity(at: position)
        stride = .zero
        airTime = 0
        landingAge = 0
        ground = checkpoint
        resetTrial(retrying: retrying)
    }
}
