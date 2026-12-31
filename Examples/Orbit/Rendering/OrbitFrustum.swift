import Foundation
import ShakerGeometry
import ShakerScene

/// The same projection as localLight. Clip W is forward depth, clip Z is
/// constant, so there is a near plane and no far cutoff.
struct OrbitFrustum {
    let eye: Vector3
    let right, vertical, forward: SIMD4<Float>
    private let leftEdge, rightEdge, bottomEdge, topEdge, depth: Vector3

    init(_ camera: Camera, width: Int, height: Int) {
        eye = camera.eye
        let f = 1 / tan(camera.verticalFOV * 0.5)
        let horizontal = f * Float(height) / Float(width)
        let x = camera.right, y = camera.vertical, z = camera.forward
        right = SIMD4(x, horizontal)
        vertical = SIMD4(y, f)
        forward = SIMD4(z, 0.04)
        depth = z
        leftEdge = (z + x * horizontal).normalized()
        rightEdge = (z - x * horizontal).normalized()
        bottomEdge = (z + y * f).normalized()
        topEdge = (z - y * f).normalized()
    }

    func intersects(_ center: Vector3, radius: Float) -> Bool {
        let v = center - eye
        // Keep tangencies through Float rounding in rotation, translation
        // and projection. Scale the allowance with the coordinates.
        let scale = max(radius, abs(center.x), abs(center.y), abs(center.z), abs(eye.x), abs(eye.y), abs(eye.z))
        let reach = radius + 32 * scale.ulp
        return dot(v, depth) + reach >= forward.w &&
            dot(v, leftEdge) >= -reach && dot(v, rightEdge) >= -reach &&
            dot(v, bottomEdge) >= -reach && dot(v, topEdge) >= -reach
    }
}

extension OrbitMesh {
    /// Read the finished local positions once per island LOD. This includes
    /// tall roofs, the Ember tunnel and baked shadows at every rotation.
    var enclosingRadius: Float {
        var squared: Float = 0
        for i in stride(from: 0, to: data.count, by: 3) {
            let p = data[i]
            squared = max(squared, Vector3(p.x, p.y, p.z).lengthSquared)
        }
        return squared.squareRoot()
    }
}
