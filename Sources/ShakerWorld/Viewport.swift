#if canImport(SwiftUI) && canImport(Metal) && ((os(WASI) && canImport(Isomer)) || (!os(WASI) && canImport(MetalKit)))
import SwiftUI
import Metal
#if os(WASI)
import Isomer
public typealias ViewportFrame = MetalViewFrame
#endif

/// A camera is local to its viewport. The root decides how to project its
/// simulation. A headless World never needs a Metal device.
@MainActor public protocol ProjectedEntity: Entity where Body: Simulation {
    associatedtype Lens
    associatedtype Display
    static var primary: Lens { get }
    static func makeDisplay() -> Display
    static func draw(_ frame: ViewportFrame, in world: World<Self>, through lens: Lens, using display: Display)
}

/// Attach a camera to an existing world or create a world owned by this view.
/// maximumDisplayScale caps the browser surface. Apple uses the native scale.
@MainActor public struct Viewport<Root: ProjectedEntity>: View {
    private let attached: World<Root>?
    @State private var owned: World<Root>?
    @State private var display = Root.makeDisplay()
    private let camera: Root.Lens
    private let scale: CGFloat

    public init(_ world: World<Root>, camera: Root.Lens = Root.primary, maximumDisplayScale: CGFloat = 2) {
        attached = world
        self.camera = camera
        scale = maximumDisplayScale
    }

    public init(camera: Root.Lens = Root.primary, maximumDisplayScale: CGFloat = 2, _ root: () -> Root) {
        attached = nil
        self.camera = camera
        scale = maximumDisplayScale
        _owned = State(initialValue: World(root))
    }

    public var body: some View {
        let render: @MainActor (ViewportFrame) -> Void = { frame in
            if let world = attached ?? owned {
                Root.draw(frame, in: world, through: camera, using: display)
            }
        }
        #if os(WASI)
        MetalView(maximumDisplayScale: scale) { frame in render(frame) }
        #else
        NativeViewport(draw: render)
        #endif
    }
}
#endif
