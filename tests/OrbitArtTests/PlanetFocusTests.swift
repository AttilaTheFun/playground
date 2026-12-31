import Foundation
import ShakerGeometry
import Testing

@Test func eclipseStreamMovesWithTheInspectorsViewOfTheOrbitalPlane() {
    let body = Flight().planet(.eclipse)
    func disk(yaw: Float, elevation: Float, angle: Float = 0) -> SIMD4<Float> {
        let focus = PlanetFocus(body, viewport: .init(x: 0, y: 0, side: 390), yaw: yaw, elevation: elevation)
        return OrbitLight.eclipseView(from: focus.camera.eye - body.center, angle: angle)
    }
    let low = disk(yaw: 0, elevation: 0.14)
    let high = disk(yaw: 0, elevation: 1.1)
    #expect(low.x > 0 && high.x > low.x + 0.45 && high.x < 0.81)
    #expect(low.z == 0 && low.w > 0.99)
    let opposite = disk(yaw: .pi, elevation: 0.14)
    #expect(opposite.z > 0.99 && opposite.w == 0)
    let rotated = disk(yaw: .pi / 2, elevation: 0.14, angle: .pi / 10)
    #expect(abs(rotated.y - low.y) < 0.0001 && abs(rotated.w - low.w) < 0.0001)
    let pole = OrbitLight.eclipseView(from: [0, 1, 0], angle: 1)
    #expect(pole.z == 0 && pole.w == 0 && pole.x.isFinite)
}

@Test func eclipseSpinWrapsAndRewindsWithoutAJumpInTheLight() {
    var body = Flight().planet(.eclipse)
    let eye = Vector3(15, 10, -11.5)
    let initial = OrbitLight.eclipseView(from: eye, angle: body.angle)
    let wrapped = OrbitLight.eclipseView(from: eye, angle: -2 * Float.pi)
    #expect(abs(initial.y - wrapped.y) < 0.0001 && abs(initial.z - wrapped.z) < 0.0001)
    let saved = body
    for _ in 0..<120 { body.advance(Flight.dt) }
    let moved = OrbitLight.eclipseView(from: eye, angle: body.angle)
    #expect(abs(moved.y - initial.y) > 0.6 && moved.x == initial.x)
    #expect(OrbitLight.eclipseView(from: eye, angle: saved.angle) == initial)
}

@Test func focusFitsTheFreeSpaceAtEveryRenderScaleAndKeepsTheSkyAligned() throws {
    for (width, height) in [(320, 568), (568, 320), (390, 772), (844, 390), (768, 1024), (1180, 800)] {
        for panel in [true, false] {
            let layout = FocusLayout(width: Double(width), height: Double(height), panel: panel)
            #expect(layout.size >= 96)
            if panel {
                #expect(layout.left >= layout.panelX + layout.panelWidth / 2 ||
                        layout.top + layout.size <= layout.panelY - 130)
            }
            for scale in [0.5, 0.625, 1.0, 1.5, 2.0] {
                let w = Int(Double(width) * scale), h = Int(Double(height) * scale)
                let v = try #require(layout.pixels(width: w, height: h))
                #expect(v.x >= 0 && v.x + v.side <= w && v.y >= 0 && v.y + v.side <= h)
                let focus = PlanetFocus(Flight().planet(.eclipse), viewport: v, yaw: -0.4, elevation: 0.35)
                let camera = focus.camera
                let sky = focus.sky(width: w, height: h)
                let center = SIMD2(Float(2 * v.x + v.side) / Float(w) - 1, 1 - Float(2 * v.y + v.side) / Float(h))
                let d = center / sky.scale
                let ray = sky.direction + camera.right * d.x + camera.vertical * d.y
                #expect((ray - camera.forward).length < 0.00001)
            }
        }
    }
    #expect(FocusLayout(width: 320, height: 300, panel: true).pixels(width: 200, height: 210) == nil)
}

@Test func changingTheOrbitCarriesThePinAndDialWithoutNonfiniteVertices() {
    for var body in FlightPlanet.system {
        for radius: Float in [2.5, 0] {
            body.adjustOrbit(to: radius)
            for dt: Float in [0, 0.1, 0.7, 5] {
                body.advance(dt)
                let path = body.center - body.pivot
                #expect(abs(path.y) < 0.00001 && path.length <= 2.5001)
                var mesh = OrbitMesh()
                mesh.orrery(body)
                if body.id == .eclipse {
                    #expect(mesh.count == 0)
                    continue
                }
                #expect(mesh.count > 0 && mesh.count < 2200)
                let finite = mesh.data.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite && $0.w.isFinite }
                #expect(finite)
                let marker = body.center - Vector3(0, 1.32 * body.radius, 0)
                let hasPin = stride(from: 0, to: mesh.data.count, by: 3).contains { i in
                    let p = mesh.data[i]
                    return (Vector3(p.x, p.y, p.z) - marker).length < body.radius * 0.07
                }
                #expect(hasPin)
            }
        }
    }
}

@Test func fullOrbitAndAllTheBuildingsStayInsideTheModelFromEveryAngle() {
    for body in FlightPlanet.system where body.id != .eclipse {
        let mesh = Islands.mesh(body.id.rawValue, radius: body.radius, detail: 2)
        let envelope = max(mesh.enclosingRadius, OrbitMesh.accentRadius(body, distance: 0))
                       + FlightTuning.Property.orbitRadius.range.upperBound
        let camera = PlanetFocus(body, viewport: .init(x: 12, y: 6, side: 540), yaw: 0.9, elevation: 0.5).camera
        let clearance = (camera.eye - camera.target).length * sin(camera.verticalFOV * 0.5)
        #expect(clearance >= envelope - 0.0001, "Clipped \(body.id)")
    }
}

@MainActor @Test func draggingTheModelDoesNotSteerTheTravelerOrProduceATuning() throws {
    var flight = Flight()
    flight.step(FlightInput(jump: true))
    let editor = FlightEditor()
    editor.show(flight)
    editor.layout = FocusLayout(width: 390, height: 772, panel: true)
    editor.planet = .frost
    #expect(editor.model(flight, width: 390, height: 772) == nil)
    editor.focused = true
    let first = try #require(editor.model(flight, width: 390, height: 772))
    editor.turnModel([70, 600])
    editor.turnModel([.infinity, .nan])
    let next = try #require(editor.model(flight, width: 390, height: 772))
    #expect(next.body == flight.planet(.frost))
    #expect(next.camera.isValid && first.camera != next.camera)
    #expect(editor.action() == nil && !editor.canUndo)
    editor.visible = false
    #expect(editor.model(flight, width: 390, height: 772) == nil)
}
