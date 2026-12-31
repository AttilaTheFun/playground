#if canImport(SwiftUI) && canImport(Metal)
import SwiftUI
import ShakerWorld
#if os(macOS) || os(iOS)
import UniformTypeIdentifiers
#endif
#if os(macOS)
import AppKit

private struct OrbitInputRegion: NSViewRepresentable {
    let controls: OrbitControls
    let embedded: Bool

    func makeNSView(context: Context) -> OrbitInputView {
        let view = OrbitInputView(frame: .zero)
        view.embedded = embedded
        view.controls = controls
        controls.devices.region = view
        return view
    }

    func updateNSView(_ view: OrbitInputView, context: Context) {
        view.embedded = embedded
        view.controls = controls
        controls.devices.region = view
    }
}
#endif

#if !os(macOS) && !ORBIT_APPLE_PREVIEW
@main
#endif
struct OrbitApp: App {
    var body: some Scene {
        WindowGroup("Orbit") { OrbitScreen() }
        #if os(macOS)
        .defaultSize(width: 1152, height: 648)
        #endif
    }
}

/// The game and a host's inspector share a single clock, take and input queue.
@MainActor public final class OrbitSession {
    let world = World { SolarSystem() }
    let lens = OrbitLens()

    /// A preview refresh can change the next flight's settings without
    /// resetting the pilot, replay or current inspector adjustments.
    public var opening: OrbitOpeningSettings? {
        get { lens.opening }
        set { lens.opening = newValue }
    }

    public init(opening: OrbitOpeningSettings? = nil, savesProgress: Bool = true) {
        lens.opening = opening
        lens.savesProgress = savesProgress
    }

    /// Shaker passes the identities of the open package and its installed example.
    public convenience init(opening: OrbitOpeningSettings?, directory: String, builtIn: String?) {
        self.init(opening: opening)
        lens.logbook = Logbook(directory: directory, builtIn: builtIn)
    }

    #if os(macOS)
    /// Call before presenting a dedicated player window. Inline previews
    /// leave the source editor in control until the player clicks the game.
    public func requestInitialFocus() {
        lens.controls.devices.initialFocusRequested = true
    }
    #endif
}

public struct OrbitScreen: View {
    private let session: OrbitSession?
    private let gravity: @MainActor (Float, Float, Float, Float) -> Float

    public init() { self.init(gravity: gravityV1) }

    public init(gravity: @escaping @MainActor (Float, Float, Float, Float) -> Float) {
        session = nil
        self.gravity = gravity
    }

    public init(session: OrbitSession, gravity: @escaping @MainActor (Float, Float, Float, Float) -> Float = gravityV1) {
        self.session = session
        self.gravity = gravity
    }

    public var body: some View {
        if let session {
            FlightSurface(session: session, gravity: gravity, embedded: true).clipped()
        } else {
            StandaloneFlight(gravity: gravity).ignoresSafeArea()
        }
    }
}

private struct StandaloneFlight: View {
    let gravity: @MainActor (Float, Float, Float, Float) -> Float
    @State private var session = OrbitSession()

    var body: some View {
        FlightSurface(session: session, gravity: gravity, embedded: false)
    }
}

private struct FlightSurface: View {
    let session: OrbitSession
    let gravity: @MainActor (Float, Float, Float, Float) -> Float
    let embedded: Bool
    private var lens: OrbitLens { session.lens }
    private var world: Expedition { session.world }

    var body: some View {
        ZStack {
            if let error = lens.error {
                VStack {
                    Text(error)
                    Button("Try again") { lens.error = nil }
                }
            } else {
                Viewport(world, camera: lens, maximumDisplayScale: CGFloat(lens.maximumDisplayScale))
                GeometryReader { geo in
                    FlightDeck(world: world, lens: lens, w: geo.size.width, h: geo.size.height)
                }
            }
        }
        #if os(macOS)
        .background(OrbitInputRegion(controls: lens.controls, embedded: embedded))
        #endif
        #if os(macOS) || os(iOS)
        .fileImporter(isPresented: Binding(
            get: { lens.replay.choosing }, set: { lens.replay.choosing = $0 }
        ), allowedContentTypes: [.data]) { result in
            if lens.stage == .title { lens.replay.read(result) }
        }
        #endif
        .onAppear {
            // An embedded session on a phone still needs both touch pads.
            #if os(macOS)
            lens.keyboardControls = embedded
            #endif
            lens.gravity = gravity
            lens.controls.activate()
        }
        .onDisappear {
            lens.replay.discard()
            lens.controls.deactivate()
            lens.sound.stop()
            lens.gravity = gravityV1
            lens.lastFrame = nil
            world.resynchronize()
        }
    }
}
#endif
