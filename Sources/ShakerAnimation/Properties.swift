import ShakerGeometry
import ShakerMaterials
import ShakerScene

/// A field identifier is qualified within a node. For example,
/// "geometry.height" and "system.Physics.RigidBody.mass" are independent.
extension Node {
    public var properties: [Field] {
        var result: [Field] = []
        func add(_ id: String, _ label: String, _ range: ClosedRange<Float>, _ value: Float, _ unit: String = "") {
            result.append(SceneInput(wrappedValue: value, id, label, range, unit: unit).projectedValue)
        }
        func include(_ fields: [Field], prefix: String) {
            for var f in fields {
                f.id = prefix + f.id
                result.append(f)
            }
        }
        for (i, axis) in ["x", "y", "z"].enumerated() {
            add("position." + axis, "Position " + axis.uppercased(), -1e6...1e6, transform.position[i], "m")
            add("scale." + axis, "Scale " + axis.uppercased(), -1e6...1e6, transform.scale[i])
        }
        if case .vase(let vase) = geometry { include(vase.fields, prefix: "geometry.") }
        if geometry != nil {
            for (i, channel) in ["red", "green", "blue"].enumerated() {
                add("material." + channel, channel, 0...1, material.base.color[i])
                add("material.emission." + channel, "Glow " + channel, 0...1e9, material.base.emission[i])
            }
            add("material.frequency", "Pattern scale", 0.0001...1e6, material.frequency)
            add("material.metallic", "Metallic", 0...1, material.base.metallic)
            add("material.roughness", "Roughness", 0...1, material.base.roughness)
            add("material.opacity", "Opacity", 0...1, material.base.opacity)
            for (i, layer) in material.layers.enumerated() {
                add("material.layer." + String(i), layer.finish.rawValue, 0...1, layer.amount)
            }
        }
        if let light {
            add("light.intensity", "Intensity", 0...1e9, light.intensity)
            add("light.radius", "Radius", 0...1e6, light.radius, light.kind == .sun ? "rad" : "m")
        }
        for component in components {
            include(component.fields, prefix: "system." + component.type + ".")
        }
        return result
    }

    public mutating func setProperty(_ key: String, to value: Float) throws {
        let matches = properties.filter { $0.id == key }
        guard matches.count == 1, matches[0].accepts(value) else { throw SceneError.invalidField(key) }
        switch key {
        case "material.metallic": material.base.metallic = value
        case "material.frequency": material.frequency = value
        case "material.emission.red": material.base.emission.x = value
        case "material.emission.green": material.base.emission.y = value
        case "material.emission.blue": material.base.emission.z = value
        case "material.roughness": material.base.roughness = value
        case "material.opacity": material.base.opacity = value
        case "material.red": material.base.color.x = value
        case "material.green": material.base.color.y = value
        case "material.blue": material.base.color.z = value
        case "light.intensity": light?.intensity = value
        case "light.radius": light?.radius = value
        default:
            if key.hasPrefix("geometry."), case .vase(var vase) = geometry {
                try vase.set(String(key.dropFirst("geometry.".count)), value: value)
                geometry = .vase(vase)
                return
            }
            if key.hasPrefix("material.layer."), let i = Int(key.dropFirst("material.layer.".count)),
                material.layers.indices.contains(i)
            {
                material.layers[i].amount = value
                return
            }
            for (i, axis) in ["x", "y", "z"].enumerated() {
                if key == "position." + axis {
                    transform.position[i] = value
                    return
                }
                if key == "scale." + axis && value != 0 {
                    transform.scale[i] = value
                    return
                }
            }
            for i in components.indices {
                let prefix = "system." + components[i].type + "."
                if let j = components[i].fields.firstIndex(where: { prefix + $0.id == key }) {
                    components[i].fields[j].value = value
                    return
                }
            }
            throw SceneError.invalidField(key)
        }
    }
}
