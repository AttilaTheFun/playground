import Foundation
import ShakerGeometry

/// Sections perpendicular to local Z. Each tint covers the strip leading
/// to that section. Round the square profiles of the pressure suit by
/// blending a circle with a fourth-power superellipse.
private extension OrbitMesh {
    func contour(_ sides: Int, square: Float) -> [SIMD2<Float>] {
        (0..<sides).map { i in
            let a = (Float(i) + 0.5) * (2 * .pi / Float(sides))
            let u = SIMD2<Float>(cos(a), sin(a))
            let p = u * u * u * u
            return u * (1 + square * (1 / (p.x + p.y).squareRoot().squareRoot() - 1))
        }
    }

    mutating func shell(
        _ profile: [(depth: Float, width: Float, height: Float, rgb: Int)], sides: Int, square: Float = 0,
        along axis: Vector3 = [0, 0, 1], at origin: Vector3 = .zero
    ) {
        let rotation = Quaternion(from: [0, 0, 1], to: axis)
        let radial = contour(sides, square: square)
        let points = profile.flatMap { s in
            radial.map { p in
                origin + rotation.rotate([p.x * s.width, p.y * s.height, s.depth])
            }
        }
        let normals = points.indices.map { i -> Vector3 in
            let j = i % sides
            let tangent = points[j == sides - 1 ? i - sides + 1 : i + 1] - points[j == 0 ? i + sides - 1 : i - 1]
            let path = points[min(i + sides, points.count - sides + j)] - points[max(j, i - sides)]
            return cross(tangent, path).normalized(or: i < sides ? -axis : axis)
        }
        for row in 1..<profile.count {
            let rgb = profile[row].rgb
            let color = tint(rgb)
            let glow: Float = rgb == PilotSuit.light ? 0.85 : 0
            for i in (row * sides)..<((row + 1) * sides) {
                let j = (i + 1) % sides == 0 ? i + 1 - sides : i + 1
                if points[i - sides] != points[j - sides] {
                    vertex(points[i - sides], normals[i - sides], color, glow: glow)
                    vertex(points[j - sides], normals[j - sides], color, glow: glow)
                    vertex(points[j], normals[j], color, glow: glow)
                }
                if points[i] != points[j] {
                    vertex(points[i - sides], normals[i - sides], color, glow: glow)
                    vertex(points[j], normals[j], color, glow: glow)
                    vertex(points[i], normals[i], color, glow: glow)
                }
            }
        }
    }
}

/// Static local geometry. Only the transforms at the joints change each frame.
enum PilotSuit {
    private static let ivory = 0xfff5da
    private static let shell = 0xe7e5d6
    private static let seam = 0x233649
    private static let teal = 0x14858c
    private static let gold = 0xffb53c
    static let light = 0x78fff1

    static let helmet: OrbitMesh = {
        var m = OrbitMesh()
        m.shell([
            (-0.357, 0, 0, 0), (-0.342, 0.157, 0.109, 0x112442),
            (-0.295, 0.254, 0.173, 0x142c50), (-0.234, 0.292, 0.198, 0x214765),
            (-0.217, 0.301, 0.210, seam), (-0.214, 0.313, 0.223, gold),
            (-0.162, 0.340, 0.259, ivory), (-0.056, 0.359, 0.299, ivory),
            (0.064, 0.353, 0.306, ivory), (0.158, 0.317, 0.274, ivory),
            (0.240, 0.243, 0.208, ivory), (0.293, 0.134, 0.119, ivory),
            (0.309, 0, 0, ivory)
        ], sides: 20, square: 0.46)
        // Brass radio dials recessed into the helmet.
        for side: Float in [-1, 1] {
            m.shell([
                (0.310, 0.095, 0.095, 0), (0.347, 0.109, 0.109, seam),
                (0.382, 0.097, 0.097, gold), (0.392, 0.076, 0.076, 0xffdf8d),
                (0.396, 0.044, 0.044, teal), (0.397, 0, 0, light)
            ], sides: 10, along: [side, 0, 0], at: [0, -0.034, 0.025])
        }
        // Streaks of sky caught in the curved glass.
        m.quad([-0.242, 0.068, -0.303], [-0.213, 0.108, -0.310],
               [-0.154, 0.135, -0.319], [-0.176, 0.108, -0.325], tint(0xbdedff), glow: 0.9)
        m.tri([-0.176, 0.108, -0.325], [-0.154, 0.135, -0.319],
              [-0.065, 0.154, -0.326], tint(0x85bedf), glow: 0.8)
        m.tri([0.165, -0.127, -0.319], [0.237, -0.074, -0.304],
              [0.209, -0.108, -0.303], tint(0x54aab9), glow: 0.7)
        return m
    }()

    static let jacket: OrbitMesh = {
        var m = OrbitMesh()
        m.shell([
            (-0.090, 0, 0, 0), (-0.049, 0.157, 0.123, seam), (0.012, 0.189, 0.150, 0x42526a),
            (0.056, 0.193, 0.150, seam), (0.097, 0.188, 0.157, shell),
            (0.215, 0.205, 0.175, ivory), (0.288, 0.203, 0.138, ivory),
            (0.330, 0.149, 0.132, teal), (0.344, 0, 0, seam)
        ], sides: 10, square: 0.36, along: [0, 1, 0])
        m.shell([
            (-0.199, 0, 0, 0), (-0.195, 0.048, 0.033, light),
            (-0.181, 0.065, 0.049, teal), (-0.146, 0.070, 0.052, seam)
        ], sides: 8, square: 1, at: [0, 0.187, 0])
        m.shell([
            (-0.163, 0, 0, 0), (-0.162, 0.051, 0.029, gold), (-0.130, 0.060, 0.030, seam)
        ], sides: 6, square: 1, at: [0, 0.035, 0])
        // Scarf wrapped over the pressure collar.
        m.shell([
            (0.288, 0.150, 0.138, 0), (0.311, 0.222, 0.192, 0xbe2f27),
            (0.344, 0.230, 0.209, 0xf34525), (0.358, 0.221, 0.207, 0xd52b20),
            (0.392, 0.229, 0.216, 0xff542b), (0.422, 0.195, 0.167, 0xff7135),
            (0.429, 0.157, 0.151, 0xcf3321)
        ], sides: 10, along: [0, 1, 0])
        return m
    }()

    static let pack: OrbitMesh = {
        var m = OrbitMesh()
        m.shell([
            (0.098, 0.142, 0.114, 0), (0.170, 0.166, 0.134, seam), (0.231, 0.162, 0.131, teal),
            (0.249, 0.153, 0.124, 0x67d5c4), (0.279, 0.138, 0.115, 0x096875),
            (0.287, 0, 0, 0x135265)
        ], sides: 10, square: 1, at: [0, 0.179, 0])
        // A four-point homing star, legible from the chase camera.
        for i in 0..<8 {
            func ray(_ n: Int) -> Vector3 {
                let a = Float(n) * (.pi / 4)
                let radius: Float = n % 2 == 0 ? 0.086 : 0.033
                return [cos(a) * radius, 0.179 + sin(a) * radius, 0.287]
            }
            m.tri([0, 0.179, 0.312], ray(i), ray(i + 1), tint(i % 2 == 0 ? 0xfff0ac : gold), glow: 0.42)
        }
        for side: Float in [-1, 1] {
            m.shell([
                (-0.019, 0, 0, 0), (-0.018, 0.043, 0.043, light),
                (0.035, 0.036, 0.036, seam), (0.054, 0.055, 0.055, gold),
                (0.090, 0.056, 0.056, seam), (0.240, 0.056, 0.056, ivory),
                (0.263, 0.054, 0.054, gold), (0.286, 0.041, 0.041, teal),
                (0.297, 0, 0, teal)
            ], sides: 6, along: [0, 1, 0], at: [side * 0.169, 0, 0.195])
        }
        return m
    }()

    static let thigh: OrbitMesh = {
        var m = OrbitMesh()
        m.shell([
            (-0.042, 0.060, 0.062, 0), (0.052, 0.100, 0.100, shell),
            (0.141, 0.096, 0.095, ivory), (0.174, 0.087, 0.087, teal),
            (0.226, 0.069, 0.072, seam)
        ], sides: 8)
        return m
    }()

    static let shin: OrbitMesh = {
        var m = OrbitMesh()
        m.shell([
            (-0.035, 0, 0, 0), (0, 0.072, 0.072, seam),
            (0.047, 0.078, 0.078, seam), (0.059, 0.087, 0.087, gold),
            (0.105, 0.091, 0.091, ivory), (0.199, 0.078, 0.078, shell)
        ], sides: 8)
        return m
    }()

    static let boot: OrbitMesh = {
        var m = OrbitMesh()
        m.shell([
            (-0.085, 0, 0, 0), (-0.085, 0.097, 0.147, seam),
            (-0.045, 0.106, 0.153, seam), (-0.026, 0.106, 0.154, teal),
            (0.031, 0.101, 0.144, ivory), (0.066, 0.084, 0.088, ivory),
            (0.067, 0, 0, shell)
        ], sides: 8, square: 0.85, along: [0, 1, 0], at: [0, 0, -0.039])
        return m
    }()

    static let sleeve: OrbitMesh = {
        var m = OrbitMesh()
        m.shell([
            (-0.085, 0, 0, 0), (-0.064, 0.067, 0.067, ivory),
            (-0.022, 0.093, 0.093, ivory), (0.040, 0.092, 0.092, ivory),
            (0.070, 0.088, 0.088, teal), (0.129, 0.078, 0.078, shell),
            (0.191, 0.064, 0.064, seam)
        ], sides: 8)
        return m
    }()

    static let cuff: OrbitMesh = {
        var m = OrbitMesh()
        m.shell([
            (-0.049, 0, 0, 0), (-0.014, 0.065, 0.065, seam),
            (0.033, 0.079, 0.079, shell), (0.094, 0.085, 0.085, ivory),
            (0.121, 0.084, 0.084, gold), (0.152, 0.075, 0.075, seam)
        ], sides: 8, square: 0.5)
        return m
    }()

    static let glove: OrbitMesh = {
        var m = OrbitMesh()
        m.shell([
            (0.149, 0.075, 0.075, 0),
            (0.200, 0.078, 0.078, teal), (0.245, 0.061, 0.061, 0x125369),
            (0.254, 0, 0, seam)
        ], sides: 8, square: 0.5)
        return m
    }()

    static let projector: OrbitMesh = {
        var m = OrbitMesh()
        m.shell([
            (0.118, 0.066, 0.066, 0), (0.168, 0.100, 0.100, seam),
            (0.239, 0.100, 0.100, teal), (0.255, 0.098, 0.098, gold),
            (0.267, 0.074, 0.074, seam), (0.273, 0, 0, light)
        ], sides: 9)
        return m
    }()
}
