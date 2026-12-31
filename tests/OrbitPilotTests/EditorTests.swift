import ShakerWorld
import Testing

@MainActor @Test func oneDragSetsAnOrbitWithUndoEvenAfterSwitchingToTraveler() {
    let editor = FlightEditor()
    editor.planet = .tide
    let original = editor.read(.orbitRadius)
    editor.begin(.orbitRadius)
    editor.adjust(.orbitRadius, value: 2)
    editor.adjust(.orbitRadius, value: 2.25)
    editor.end()
    #expect(editor.action() == FlightTuning(property: .orbitRadius, value: 2.25, planet: .tide))
    #expect(editor.action() == nil)
    editor.traveler = true
    editor.applyHistory(back: true)
    #expect(!editor.traveler && !editor.canUndo && editor.canRedo)
    #expect(editor.action() == FlightTuning(property: .orbitRadius, value: original, planet: .tide))
    editor.planet = .eclipse
    editor.adjust(.orbitRadius, value: 1)
    #expect(editor.action() == nil)
    editor.applyHistory(back: false)
    #expect(editor.planet == .tide && editor.read(.orbitRadius) == 2.25)
}

@MainActor @Test func draggingGravityChangesOnePlanetOnTheNextTickAndReplays() throws {
    let world = Expedition { SolarSystem() }
    let editor = FlightEditor()
    editor.synchronize(world.state)
    editor.planet = .frost
    let initial = editor.read(.gravity)
    editor.begin(.gravity)
    editor.adjust(.gravity, value: 8)
    editor.adjust(.gravity, value: 6)
    editor.end()
    #expect(!editor.visible)
    #expect(world.state.planet(.frost).gravity == initial)
    editor.synchronize(world.state)
    #expect(editor.read(.gravity) == 6)
    world.advance(FlightInput(tune: editor.action()))
    #expect(editor.action() == nil)
    #expect(world.state.planet(.frost).gravity == 6)
    #expect(world.state.planet(.meadow).gravity == Flight().planet(.meadow).gravity)
    editor.planet = .meadow
    editor.applyHistory(back: true)
    #expect(editor.planet == .frost)
    #expect(!editor.canUndo && editor.canRedo)
    world.advance(FlightInput(tune: editor.action()))
    #expect(world.state.planet(.frost).gravity == initial)
    editor.applyHistory(back: false)
    world.advance(FlightInput(tune: editor.action()))
    let expected = world.state
    let playback = Expedition { SolarSystem() }
    try playback.load(world.recording)
    playback.seek(to: world.tick)
    #expect(expected.planet(.frost).gravity == 6)
    #expect(playback.state == expected)
}

@MainActor @Test func pausedInspectorPreservesPendingChangesAndResetsBetweenFlights() {
    let editor = FlightEditor()
    editor.adjust(.jumpSpeed, value: .infinity)
    #expect(editor.action() == nil)
    editor.adjust(.jumpSpeed, value: 50)
    editor.adjust(.steering, value: 3)
    editor.synchronize(Flight())
    #expect(editor.read(.jumpSpeed) == FlightTuning.Property.jumpSpeed.range.upperBound)
    #expect(editor.read(.steering) == 3)
    #expect(editor.action()?.property == .jumpSpeed)
    editor.reset()
    editor.synchronize(Flight())
    #expect(editor.action() == nil)
    #expect(!editor.canUndo && !editor.canRedo)
    #expect(editor.read(.jumpSpeed) == Flight().jumpSpeed)
}
