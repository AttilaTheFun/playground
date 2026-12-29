import Foundation
import ShakerGeometry
import ShakerScene

extension Camera {
    /// Displacements are fractions of viewport height. Start each gesture
    /// with a stable camera to avoid integrating the same drag twice.
    public func orbit(_ delta: Point2) -> Camera {
        var result = self
        let offset = eye - target
        let r = offset.length
        let elevation = asin(max(-1, min(1, offset.y / r)))
        let pitch = max(-1.54, min(1.54, elevation + delta.y * 3.2))
        let yaw = atan2(offset.x, offset.z) - delta.x * 4.6
        let h = r * cos(pitch)
        result.eye = target + Vector3(sin(yaw) * h, sin(pitch) * r, cos(yaw) * h)
        result.up = [0, 1, 0]
        return result
    }

    public func pan(_ delta: Point2) -> Camera {
        let distance = 2 * (eye - target).length * tan(verticalFOV * 0.5)
        let offset = (vertical * delta.y - right * delta.x) * distance
        var result = self
        result.eye += offset
        result.target += offset
        return result
    }

    public func dolly(_ factor: Float) -> Camera {
        var result = self
        let distance = min(5000, max(0.02, (eye - target).length * factor))
        result.eye = target - forward * distance
        return result
    }
}

extension Frame {
    public func focus(_ path: String, from camera: Camera, aspect: Float) -> Camera? {
        var low = Vector3(repeating: Float.infinity)
        var high = -low
        for obj in objects where obj.path == path || obj.path.hasPrefix(path + "/") {
            for vertex in obj.mesh.vertices {
                let p = obj.basis.point(vertex.position)
                for i in 0..<3 {
                    low[i] = min(low[i], p[i])
                    high[i] = max(high[i], p[i])
                }
            }
        }
        guard low.finite, high.finite, aspect > 0 else { return nil }
        let radius = (high - low).length * 0.5
        let distance = radius * 1.12 / sin(atan(tan(camera.verticalFOV * 0.5) * min(1, aspect)))
        var result = camera
        result.target = (low + high) * 0.5
        result.eye = result.target - camera.forward * max(0.02, distance)
        return result
    }
}

public enum TransformTool: String, CaseIterable, Sendable {
    case move, rotate, scale
}

/// A handle is anchored at the node's origin. Translation follows a parent's
/// axis. Rotation and scale use the selected object's local axes.
public struct Handle: Sendable {
    public let axis: Int
    public let start: Point2
    public let end: Point2
    private let unit: Vector3
    private let tool: TransformTool
    private let initial: Transform
    private let pixelsPerUnit: Float

    public init?(axis: Int, tool: TransformTool, node: Transform, parent: Basis, camera: Camera, viewport: Point2)
    {
        guard (0..<3).contains(axis), viewport.x > 0, viewport.y > 0 else { return nil }
        self.axis = axis
        self.tool = tool
        self.initial = node
        var u = Vector3.zero
        u[axis] = 1
        unit = u
        let p = parent.point(node.position)
        let axisInWorld = parent.direction(tool == .move ? u : node.rotation.rotate(u))
        let depth = dot(p - camera.eye, camera.forward)
        let aspect = viewport.x / viewport.y
        guard depth > 0, let uv = camera.project(p, aspect: aspect) else { return nil }
        let step = depth * 0.001 / axisInWorld.length
        guard let next = camera.project(p + axisInWorld * step, aspect: aspect) else { return nil }
        let delta = (next - uv) * viewport
        let norm = (delta.x * delta.x + delta.y * delta.y).squareRoot()
        guard norm > 0.0001 else { return nil }
        pixelsPerUnit = norm / step
        start = uv * viewport
        end = start + delta * (78 / norm)
    }

    public func rotationDelta(_ displacement: Point2) -> Float {
        let d = (end - start) / 78
        return (d.x * displacement.x + d.y * displacement.y) * 0.014
    }

    public func applying(_ displacement: Point2) -> Transform {
        let d = (end - start) / 78
        let pixels = d.x * displacement.x + d.y * displacement.y
        var transform = initial
        switch tool {
        case .move: transform.position += unit * (pixels / pixelsPerUnit)
        case .rotate:
            transform.rotation = initial.rotation * Quaternion(axis: unit, radians: rotationDelta(displacement))
        case .scale: transform.scale[axis] *= exp(max(-6, min(6, pixels * 0.01)))
        }
        return transform
    }
}
