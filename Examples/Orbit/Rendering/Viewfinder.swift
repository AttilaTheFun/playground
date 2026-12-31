#if canImport(SwiftUI) && canImport(Metal)
import Foundation
import Metal
import Observation
import ShakerGeometry
import ShakerScene
import ShakerWorld
#if os(WASI)
import IsomerMetalWeb
#endif

enum Stage { case title, exploring, paused, theater, complete }

@MainActor @Observable final class OrbitLens {
    var stage = Stage.title {
        didSet {
            controls.changeStage(theater: stage == .theater, menu: stage != .exploring && stage != .theater)
            showMenu(nil)
        }
    }
    var keyboardControls = false
    var hasInspector = false
    var focused = false
    @ObservationIgnored let film = Theater()
    @ObservationIgnored let replay = ReplaySession()
    @ObservationIgnored let editor = FlightEditor()
    private(set) var maximumDisplayScale = 1.5
    #if os(WASI)
    @ObservationIgnored let swift = SwiftSession()
    @ObservationIgnored fileprivate var resolution = FlightResolution()
    private var editing: Bool { editor.visible || hasInspector || swift.visible }
    fileprivate var singleSample: Bool { stage == .exploring && !editing && resolution.singleSample }
    #endif
    @ObservationIgnored private var previousStage: Stage = .paused
    private(set) var theaterControl = WalkControl.touch
    var muted = false {
        didSet { if muted { sound.stop() } }
    }
    @ObservationIgnored let sound = AudioOutput()
    var error: String?
    var status = ""
    var notes = ""
    var hint = ""
    private(set) var stickBearing: SIMD2<Float>?
    private(set) var mode: GravityTool? = .attract
    var field = "Attract"
    var watching = false
    var expert = false
    var unlocked = false
    var resumeName = ""
    private(set) var showingFlights = false
    var trialName = ""
    var charge = 0
    var releaseReady = false
    var bubbleTint = 0
    @ObservationIgnored private var log = FlightLog()
    @ObservationIgnored var logbook = Logbook()
    @ObservationIgnored var savesProgress = true
    private(set) var saveIssue: FlightLog.SaveIssue?
    var savedOvertones: Set<PlanetID> { replay.visiting ? [] : log.earned }
    @ObservationIgnored private var loaded = false
    @ObservationIgnored private var tour: [FlightInput] = []
    @ObservationIgnored private var tourRecovery = TourRecovery()
    @ObservationIgnored private var resumingTour = false
    @ObservationIgnored private var celebrated = false
    @ObservationIgnored let controls = OrbitControls(menu: true)
    @ObservationIgnored private var menu: FlightMenu?
    private(set) var padFocus: FlightMenu.Item?
    var opening: OrbitOpeningSettings?
    var openingSettings: [FlightTuning] { opening?.changes ?? OpeningSettings.changes }
    @ObservationIgnored var gravity: @MainActor (Float, Float, Float, Float) -> Float = gravityV1
    @ObservationIgnored var recent = FlightInput()
    @ObservationIgnored var time: Float = 0
    @ObservationIgnored var lastFrame: Double?
    @ObservationIgnored var intro: Float = 1
    @ObservationIgnored var pitch: Float = 0
    @ObservationIgnored private var portraitPass = PortraitPass()

    func showFlights(_ visible: Bool) {
        controls.releaseAll()
        showMenu(nil)
        showingFlights = visible
    }

    func showMenu(_ menu: FlightMenu?) {
        self.menu = menu
        if let menu, case .gamepad = controls.walkControl { padFocus = menu.select(padFocus) }
        else { padFocus = nil }
    }

    func choose(_ item: FlightMenu.Item, in world: Expedition, fromPad: Bool = false) {
        if !fromPad { controls.usedTouchControls() }
        switch item {
        case .begin: start(world, guided: false)
        case .resumeSave: resume(world)
        case .watch: start(world, guided: true)
        case .flights: showFlights(true)
        case .trials: start(world, guided: false, trials: true)
        case .watchTrials: start(world, guided: true, trials: true)
        case .back: showFlights(false)
        case .listen:
            world.advance(FlightInput(listen: world.state.trail == nil))
            transition(.exploring)
        case .retrySave: retrySave()
        case .openNewerSave: openNewerSave(world)
        case .resume, .explore: transition(.exploring)
        case .checkpoint:
            watching = false
            transition(.exploring)
            controls.reset()
        case .countermelody: encore(world, trials: true)
        case .encore: encore(world)
        case .theater: openTheater(world)
        case .mute: muted.toggle()
        case .title: returnToTitle(world)
        }
    }

    private func updateProgress() {
        resumeName = log.location
        unlocked = log.unlocked
        saveIssue = savesProgress ? (logbook.conflict ? .conflict : log.saveIssue) : nil
    }

    func retrySave() {
        guard savesProgress, !replay.visiting, saveIssue == .storage else { return }
        log.retry { logbook.save($0) }
        updateProgress()
    }

    /// Only an explicit choice adopts the other tab's checkpoint. Resume
    /// keeps the current take in memory and leaves the write conflict in place.
    private func openNewerSave(_ world: Expedition) {
        guard savesProgress, !replay.visiting, saveIssue == .conflict else { return }
        let newer = logbook.load()
        guard !logbook.conflict else { return }
        log = newer
        updateProgress()
        // The other tab may have completed a tour without saving a flight.
        if resumeName.isEmpty { returnToTitle(world) }
        else { resume(world) }
    }

    /// Confirm always follows the visible primary action. The list has
    /// several destinations and requires choosing one explicitly.
    func confirm(_ world: Expedition) {
        guard !showingFlights, !replay.presenting else { return }
        switch stage {
        case .title:
            if resumeName.isEmpty { start(world, guided: false) }
            else { resume(world) }
        case .complete: encore(world, trials: true)
        case .paused: transition(.exploring)
        case .exploring, .theater: break
        }
    }

    func resume(_ world: Expedition) {
        do { try log.resume(world) }
        catch {
            resumeName = ""
            return
        }
        saveIssue = nil
        film.clear()
        watching = false
        editor.reset()
        intro = 0
        celebrated = false
        portraitPass = PortraitPass()
        controls.resetView()
        pitch = 0
        transition(.exploring)
    }

    func start(_ world: Expedition, guided: Bool, trials: Bool = false) {
        log.start(world, guided: guided, trials: trials, settings: openingSettings)
        saveIssue = nil
        tour = guided ? (trials ? FlightTour.countermelody : FlightTour.inputs) : []
        film.clear()
        editor.reset()
        editor.synchronize(world.state)
        intro = trials ? 0 : 1
        watching = guided
        celebrated = false
        portraitPass = PortraitPass()
        controls.resetView()
        pitch = 0
        transition(.exploring)
    }

    func encore(_ world: Expedition, trials: Bool = false) {
        if replay.visiting {
            let found = world.state.secrets
            world.advance(FlightInput(encore: !trials, countermelody: trials ? true : nil,
                                      overtones: found.isEmpty ? nil : Flight.mask(for: found)))
        } else {
            world.advance(log.opening(trials: trials, encore: true))
        }
        celebrated = false
        watching = false
        portraitPass = PortraitPass()
        controls.resetView()
        transition(.exploring)
    }

    func openTheater(_ world: Expedition) {
        guard world.recording.duration > 0, stage != .theater, stage != .title else { return }
        previousStage = stage
        film.open(world)
        if stage == .complete { film.setDirector(true) }
        transition(.theater)
    }

    enum ReplayAction { case watch, beginning, play }

    /// Playback uses the recorded impulses. Joining at the exact frame
    /// gives control to this project's gravity function on the next tick.
    func openReplay(_ world: Expedition, _ action: ReplayAction) {
        guard stage == .title, let link = replay.offer else { return }
        do { try world.load(link.recording) }
        catch { replay.dismiss(); return }
        replay.dismiss()
        replay.visiting = true
        film.clear()
        editor.reset()
        tour = []
        intro = 0
        pitch = 0
        watching = false
        celebrated = false
        portraitPass = PortraitPass()
        controls.resetView()
        world.seek(to: action == .beginning ? 0 : link.start)
        recent = world.recording.input(at: world.tick - 1) ?? FlightInput()
        previousStage = .title
        film.open(world)
        film.setDirector(true)
        transition(.theater)
        // Use the same branch as Theater. Swap takes and guest isolation
        // work even when the player goes straight from the link to flight.
        if action == .play { closeTheater(world, resumeHere: true) }
        else { film.toggle(world) }
    }

    func returnToTitle(_ world: Expedition) {
        replay.dismiss()
        replay.visiting = false
        film.clear()
        editor.reset()
        world.restore(Flight())
        intro = 1
        pitch = 0
        recent = FlightInput()
        watching = false
        celebrated = false
        portraitPass = PortraitPass()
        controls.resetView()
        transition(.title)
    }

    func closeTheater(_ world: Expedition, resumeHere: Bool) {
        guard stage == .theater else { return }
        sound.stop()
        if !resumeHere && previousStage == .title {
            returnToTitle(world)
            return
        }
        film.close(world, resumeHere: resumeHere)
        recent = world.recording.input(at: world.tick - 1) ?? FlightInput()
        if resumeHere {
            // A look on the original flight may still be in the future.
            portraitPass = PortraitPass()
            editor.reset()
            watching = false
            celebrated = world.state.won && world.state.dawn >= 1
        }
        transition(resumeHere ? .exploring : previousStage)
    }

    func dismissExport() {
        replay.discard()
        film.playing = false
        sound.stop()
        film.cancelExport()
        controls.releaseAll()
    }

    func transition(_ stage: Stage) {
        replay.discard()
        tourRecovery = TourRecovery()
        resumingTour = watching && stage == .exploring
        if stage != .exploring {
            editor.end()
            editor.visible = false
            sound.stop()
        }
        self.stage = stage
        showingFlights = false
    }

    func update(_ world: Expedition, at now: Double) {
        let previous = lastFrame ?? now
        let interval = now - previous
        let dt = Float(min(0.08, max(0, interval)))
        #if os(WASI)
        resolution.observe(interval: interval, playing: stage == .exploring, editing: editing)
        if maximumDisplayScale != resolution.scale { maximumDisplayScale = resolution.scale }
        #endif
        if !loaded {
            loaded = true
            #if os(WASI)
            if platformView?.isEditorPreview() == true { savesProgress = false }
            #elseif os(macOS)
            if OrbitBenchmark.active != nil { savesProgress = false }
            #endif
            if savesProgress { log = logbook.load() }
            updateProgress()
        }
        if stage == .title { time += dt }
        lastFrame = now
        #if os(WASI)
        pollWebDevices()
        swift.update(lens: self, world: world)
        replay.poll(stage: stage, film: film)
        #endif
        controls.poll()
        if let menu {
            if case .gamepad = controls.walkControl {
                if padFocus == nil { padFocus = menu.primary }
            } else if padFocus != nil { padFocus = nil }
        }
        #if os(macOS)
        if focused != controls.devices.focused { focused = controls.devices.focused }
        #endif
        while let command = controls.nextCommand(exporting: stage == .theater && film.exporting) {
            if replay.presenting {
                if command == .back { replay.dismiss() }
                else if command == .confirm { openReplay(world, .watch) }
                continue
            }
            #if os(WASI)
            if swift.visible {
                if command == .back {
                    if swift.pendingLink != nil { swift.decline() } else { swift.close() }
                }
                continue
            }
            #endif
            switch command {
            case .pause, .back:
                if showingFlights { showFlights(false) }
                else if stage == .theater && film.exporting { dismissExport() }
                else if stage == .theater { closeTheater(world, resumeHere: false) }
                else if stage != .title { transition(stage == .exploring ? .paused : .exploring) }
            case .theater:
                if stage == .theater { closeTheater(world, resumeHere: false) }
                else { openTheater(world) }
            case .navigate(let step):
                padFocus = menu?.select(padFocus, step: step)
            case .confirm:
                if case .gamepad = controls.walkControl, let menu {
                    let choice = menu.select(padFocus)
                    padFocus = choice
                    choose(choice, in: world, fromPad: true)
                } else if case .gamepad = controls.walkControl, stage == .exploring && watching {
                    controls.releaseAll()
                    watching = false
                } else {
                    confirm(world)
                }
            case .playPause: film.toggle(world)
            case .lastJump:
                sound.stop()
                film.lastJump(world)
            case .seek(let offset):
                sound.stop()
                film.scrub(world, to: world.tick + offset)
            case .playHere: closeTheater(world, resumeHere: true)
            }
        }
        if stage == .exploring {
            func didAdvance(_ flight: Flight) {
                portraitPass.advance(flight, turn: recent.turn, pitch: controls.pitch)
                if !muted { sound.step(flight, tour: watching, interval: interval) }
            }
            intro = max(0, intro - 1.42 * dt)
            // Blur and resume can both arrive before another draw.
            if resumingTour {
                world.resynchronize()
                resumingTour = false
            }
            let ready = watching && !muted && sound.webReady
            let steps = world.advance(at: now, didAdvance: didAdvance) {
                #if os(WASI)
                let allowPadRetry = !editor.visible && !swift.visible
                #else
                let allowPadRetry = !editor.visible
                #endif
                let command = controls.sample(for: watching ? nil : world.state, allowPadRetry: allowPadRetry)
                if watching && world.tick < tour.count {
                    recent = tour[world.tick]
                } else {
                    #if os(WASI)
                    recent = world.state.activating(command, using: swift.live ? swift.impulse : gravity)
                    #else
                    recent = world.state.activating(command, using: gravity)
                    #endif
                }
                if let adjustment = editor.action() { recent.tune = adjustment }
                return recent
            }
            if watching {
                tourRecovery.advance(world, interval: interval, steps: steps, inputs: tour,
                                     ready: ready && sound.webReady) { input, flight in
                    recent = input
                    didAdvance(flight)
                }
            }
            if !replay.visiting && log.capture(world, watching: watching, save: { !savesProgress || logbook.save($0) }) {
                updateProgress()
            }
            pitch += (controls.pitch-pitch) * min(1,dt*14)
        } else if stage == .theater {
            if theaterControl != controls.walkControl { theaterControl = controls.walkControl }
            if !film.exporting {
                let pad = controls.theaterCamera
                if pad.look != .zero || pad.move != .zero { film.manual() }
                if pad.look != .zero { film.rig.rotate(pad.look.x * dt * 212, pad.look.y * dt * 212) }
                if pad.move != .zero { film.rig.fly(pad.move * dt * 450, around: world.state) }
            }
            film.advance(world, from: previous, to: now) { flight in
                if !muted && film.speed == 1 { sound.step(flight) }
            }
            if !film.playing && film.delivery != .recording { sound.stop() }
            recent = world.recording.input(at: world.tick - 1) ?? FlightInput()
        } else {
            world.resynchronize()
        }
        let flight = world.state
        let text = flight.ground.map { String(describing: $0).uppercased() } ?? "IN FLIGHT"
        if status != text { status = text }
        let trial = flight.trialPresentation
        let isExpert = flight.countermelody != nil
        if expert != isExpert { expert = isExpert }
        let name = trial?.name ?? ""
        if trialName != name { trialName = name }
        let ready = trial?.ready ?? false
        if releaseReady != ready { releaseReady = ready }
        if bubbleTint != flight.bubbleTint { bubbleTint = flight.bubbleTint }
        let level = Int(min(1, max(0, trial?.progress ?? 0)) * 40)
        if charge != level { charge = level }
        let tally = isExpert ? "✦ " + String(flight.countermelody?.cleared.count ?? 0) + "/6"
            : "♪ " + String(flight.lit.count) + "/6"
        if notes != tally { notes = tally }
        let available = flight.switchableTool
        if mode != available { mode = available }
        let walk: WalkControl = watching || editor.visible ? .watching : controls.walkControl
        let guide = flight.controlPrompt(keyboard: keyboardControls, trial: trial, walk: walk)
        let showBearing = stage == .exploring && !keyboardControls && walk == .touch && recent.move == .zero
        let bearing = showBearing ? WalkingGuide.firstWalkBearing(flight, keeping: stickBearing) : nil
        if stickBearing != bearing { stickBearing = bearing }
        if field != guide.action { field = guide.action }
        var prompt = guide.text
        if flight.discoveryAge < 2.45 {
            prompt = "Overtone found  ·  " + String(flight.secrets.count) + " / 5"
        }
        if hint != prompt { hint = prompt }
        if flight.won && flight.dawn >= 1 && !celebrated && stage == .exploring {
            celebrated = true
            watching = false
            transition(.complete)
        }
    }

    func shot(_ state: Flight, aspect: Float) -> Camera {
        if stage == .theater { return film.rig.camera(state, aspect: aspect) }
        let follow = FollowCamera.shot(state, aspect: aspect, intro: intro, pitch: pitch, time: time)
        return portraitPass.shot(state, following: follow, aspect: aspect, pitch: pitch)
    }
}

@MainActor final class FlightDisplay {
    private var renderer: OrbitRenderer?
    #if os(WASI)
    private var observation: WebMetalDeviceObservation?
    #endif

    func render(_ frame: ViewportFrame, world: Expedition, lens: OrbitLens) throws {
        guard lens.error == nil else { return }
        if renderer?.device !== frame.device || renderer?.format != frame.texture.pixelFormat {
            #if os(WASI)
            observation?.cancel()
            observation = WebMetalDeviceObservation(device: frame.device) { [weak lens, weak self] event in
                guard case .deviceLost = event else { return }
                self?.renderer = nil
                lens?.film.cancelCapture()
                lens?.stage = .paused
                lens?.error = "Graphics connection interrupted."
            }
            #endif
            renderer = try OrbitRenderer(frame)
        }
        let aspect = Float(frame.texture.width) / Float(max(frame.texture.height, 1))
        #if os(WASI)
        lens.swift.aspect = aspect
        lens.resolution.canReduceSamples = renderer?.canReduceSamples == true
        #endif
        lens.update(world, at: ProcessInfo.processInfo.systemUptime)
        #if os(WASI)
        renderer?.preferSingleSample = lens.singleSample
        let finishing = lens.stage == .theater && lens.film.prepareFinalMovieFrame(sound: lens.sound)
        #endif
        let focus = lens.stage == .exploring ? lens.editor.model(world.state, width: frame.texture.width,
                                                                 height: frame.texture.height) : nil
        try renderer?.draw(frame, flight: world.state, camera: focus?.camera ?? lens.shot(world.state, aspect: aspect),
                           titleTime: lens.time, input: lens.stage == .title ? FlightInput() : lens.recent,
                           intro: lens.stage == .theater ? 0 : Flight.smooth(lens.intro),
                           walkingGuide: lens.stage == .exploring && !lens.watching,
                           focus: focus)
        #if os(WASI)
        if finishing {
            guard renderer != nil, frame.texture.width > 0, frame.texture.height > 0 else {
                lens.film.cancelCapture()
                return
            }
            lens.film.submittedFinalMovieFrame()
        }
        lens.swift.submitted(lens: lens, world: world)
        #endif
        #if os(macOS)
        OrbitBenchmark.active?.submitted(frame, world: world, lens: lens)
        #endif
    }
}

extension SolarSystem: ProjectedEntity {
    static var primary: OrbitLens { OrbitLens() }
    static func makeDisplay() -> FlightDisplay { FlightDisplay() }
    static func draw(_ frame: ViewportFrame, in world: Expedition, through lens: OrbitLens, using display: FlightDisplay) {
        do {
            try display.render(frame, world: world, lens: lens)
        } catch {
            #if os(WASI)
            lens.film.cancelCapture()
            #endif
            lens.error = String(describing: error)
            #if os(macOS)
            if let check = OrbitBenchmark.active { check.fail(String(describing: error)) }
            #endif
        }
    }
}
#endif
