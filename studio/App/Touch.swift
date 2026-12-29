#if os(iOS)
import ShakerGeometry
import ShakerRendering
import ShakerScene
import SwiftUI
import UIKit

/// Keep screen-space picking in the drawable's coordinate system, including
/// when the scene uses a letterboxed camera or an inspector is open.
struct ViewportTouch: UIViewRepresentable {
    let session: Session

    func makeCoordinator() -> Coordinator { Coordinator(session) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        let controller = context.coordinator
        let orbit = UIPanGestureRecognizer(target: controller, action: #selector(Coordinator.drag))
        orbit.maximumNumberOfTouches = 1
        let pinch = UIPinchGestureRecognizer(target: controller, action: #selector(Coordinator.pinch))
        let pan = UIPanGestureRecognizer(target: controller, action: #selector(Coordinator.pan))
        pan.minimumNumberOfTouches = 2
        pan.maximumNumberOfTouches = 2
        pinch.delegate = controller
        let tap = UITapGestureRecognizer(target: controller, action: #selector(Coordinator.tap))
        for gesture: UIGestureRecognizer in [orbit, pinch, pan, tap] { view.addGestureRecognizer(gesture) }
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.session = session
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var session: Session
        private var origin = Point2.zero

        init(_ session: Session) { self.session = session }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            (other as? UIPanGestureRecognizer)?.minimumNumberOfTouches == 2
        }

        private func point(_ p: CGPoint) -> Point2 { [Float(p.x), Float(p.y)] }

        @objc func tap(_ gesture: UITapGestureRecognizer) {
            guard let view = gesture.view, view.bounds.width > 1, view.bounds.height > 1 else { return }
            session.pick(point(gesture.location(in: view)),
                         viewport: [Float(view.bounds.width), Float(view.bounds.height)])
        }

        @objc func drag(_ gesture: UIPanGestureRecognizer) {
            guard let view = gesture.view else { return }
            let translation = point(gesture.translation(in: view))
            switch gesture.state {
            case .began:
                session.endNavigation()
                origin = point(gesture.location(in: view)) - translation
            case .changed, .ended: break
            default: session.endNavigation(); return
            }
            session.navigate(start: origin, delta: translation,
                             viewport: [Float(view.bounds.width), Float(view.bounds.height)],
                             finished: gesture.state == .ended)
        }

        @objc func pinch(_ gesture: UIPinchGestureRecognizer) {
            guard gesture.state == .changed, gesture.scale > 0 else { return }
            session.zoom(1 / Float(gesture.scale))
            gesture.scale = 1
        }

        @objc func pan(_ gesture: UIPanGestureRecognizer) {
            guard let view = gesture.view, view.bounds.height > 1, gesture.state == .changed else { return }
            session.followingCamera = false
            session.camera = session.camera.pan(point(gesture.translation(in: view)) / Float(view.bounds.height))
            gesture.setTranslation(.zero, in: view)
        }
    }
}
#endif
