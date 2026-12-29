#if os(macOS) || os(iOS)
import Destruction
import Physics
import ShakerAnimation
import ShakerDocument
import ShakerGeometry
import ShakerMaterials
import ShakerScene
import SwiftUI

private func title(_ name: String) -> String {
    name.prefix(1).uppercased() + name.dropFirst()
}

struct ObjectList: View {
    let session: Session
    let inspect: () -> Void

    private func toggle(_ entry: Branch) {
        session.change(.hide(path: entry.path, hidden: !entry.node.hidden))
    }

    private func select(_ entry: Branch) {
        session.select(entry.path)
        inspect()
    }

    var body: some View {
        List(Hierarchy(session: session).rows, id: \.path) { entry in
            HStack(spacing: 0) {
                if !entry.node.children.isEmpty {
                    let open = session.expanded.contains(entry.path)
                    Button {
                        if open { session.expanded.remove(entry.path) }
                        else { session.expanded.insert(entry.path) }
                    } label: {
                        Label(open ? "Collapse" : "Expand", systemImage: open ? "chevron.down" : "chevron.right")
                            .labelStyle(.iconOnly).frame(minWidth: hitSize, minHeight: hitSize)
                            .contentShape(Rectangle())
                    }
                }
                Button {
                    select(entry)
                } label: {
                    Label(title(entry.node.name), systemImage: entry.node.light != nil ? "lightbulb" :
                          entry.node.geometry == nil ? "folder" : "cube")
                        .lineLimit(2)
                        .foregroundStyle(entry.path == session.path ? Color.accentColor : Color.primary)
                        .frame(maxWidth: .infinity, minHeight: hitSize, alignment: .leading)
                        .contentShape(Rectangle())
                }
                if entry.animated || entry.animatedChildren {
                    Image(systemName: entry.animated ? "diamond.fill" : "diamond")
                        .font(.caption).foregroundStyle(.orange)
                        .accessibilityLabel(entry.animationLabel)
                }
                Button {
                    toggle(entry)
                } label: {
                    Label(entry.node.hidden ? "Show" : "Hide", systemImage: entry.node.hidden ? "eye.slash" : "eye")
                        .labelStyle(.iconOnly).frame(minWidth: hitSize, minHeight: hitSize)
                        .contentShape(Rectangle())
                }.foregroundStyle(.secondary)
                .accessibilityLabel((entry.node.hidden ? "Show " : "Hide ") + entry.node.name)
            }
            .padding(.leading, CGFloat(min(entry.depth, 5)) * 10)
            .buttonStyle(.plain)
            .contextMenu {
                Button("Inspect") { select(entry) }
                Button(entry.node.hidden ? "Show" : "Hide") { toggle(entry) }
                Button("Remove", role: .destructive) { session.change(.remove(path: entry.path)) }
            }
        }.listStyle(.plain)
    }

    private var hitSize: CGFloat {
        #if os(iOS)
        44
        #else
        26
        #endif
    }
}

struct PropertyForm: View {
    let session: Session
    @Environment(\.self) private var environmentValues
    let editingMaterial: Bool
    let importLighting: () -> Void

    private func controls(_ fields: [Field], inputs: Bool = false) -> some View {
        ForEach(fields, id: \.id) { field in
            Inspector(session: session).control(field, input: inputs)
        }
    }

    var body: some View {
        Form {
            if let inputs = session.scene.inputs, !inputs.isEmpty {
                Section("Scene Inputs") {
                    if !session.inputsReady { Text("Build Scene.swift to enable inputs.").font(.caption) }
                    controls(inputs, inputs: true)
                }
            }
            if let node = session.node, let path = session.path {
                if node.geometry != nil && editingMaterial {
                    material(node, path: path)
                } else {
                    properties(node, path: path)
                }
            } else {
                Text("Select an object in the scene or the object list.").foregroundStyle(.secondary)
            }
            environment
            Section("Scene") {
                LabeledContent("Meshes", value: String(session.frame.objects.count))
                LabeledContent("Triangles", value: String(session.triangleCount))
                if session.hasPhysics { Text(session.physicsLabel) }
                if session.editor.document.animation == nil {
                    Button("Create Clip") { session.newAnimation() }
                    if session.hasPhysics {
                        Text("Keyframes replace physics playback. Undo restores the simulation.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }.formStyle(.grouped)
        #if os(iOS)
        .contentMargins(.top, 8, for: .scrollContent)
        #endif
    }

    @ViewBuilder private func properties(_ node: Node, path: String) -> some View {
        let fields = node.properties
        let profile = fields.filter { $0.id.hasPrefix("geometry.") }
        Section(title(node.name)) {
            if let reference = node.asset, let asset = try? session.models.asset(reference.id) {
                Picker("Finish", selection: Binding(get: { reference.style }, set: { session.restyle(path, style: $0) })) {
                    ForEach(asset.styles, id: \.id) { style in Text(style.title).tag(style.id) }
                }
            }
            if session.frozenProfile && !profile.isEmpty {
                Text("This shape uses saved samples. Rebuild Radius.swift to edit it.").font(.caption)
            }
            controls(profile)
            controls(fields.filter { $0.id.hasPrefix("light.") || $0.id.hasPrefix("system.Shaker.FinishInputs.") })
            LabeledContent("Position (m)") {
                let p = node.transform.position
                Text("\(number(p.x)), \(number(p.y)), \(number(p.z))").monospacedDigit()
            }
        }
        if session.editor.document.animation == nil, node.geometry != nil, path == node.id,
           node.component(StaticCollider.type) == nil, node.component(Launch.type) == nil {
            systems(node, path: path)
        }
        ForEach(node.components.filter { $0.type != "Shaker.FinishInputs" }, id: \.type) { component in
            let prefix = "system." + component.type + "."
            let sliders = fields.filter { $0.id.hasPrefix(prefix) }
            if !sliders.isEmpty {
                Section(componentTitle(component.type)) {
                    controls(sliders.filter { $0.id != "system.Destruction.Brittle.damage" })
                    if let initial = Durability(node: node), component.type == Brittle.type {
                        let damage = session.presented.node(at: path).flatMap(Durability.init(node:))?.damage ?? initial.health
                        LabeledContent("Damage", value: number(damage))
                    }
                }
            }
        }
        Section {
            Button("Remove Object", role: .destructive) { session.change(.remove(path: path)) }
        }
    }

    private func componentTitle(_ type: String) -> String {
        switch type {
        case RigidBody.type: "Physical Properties"
        case Brittle.type: "Breakable"
        case Launch.type: "Launch"
        case StaticCollider.type: "Collision"
        case "Physics.ContactSphere": "Contact"
        default: type.split(separator: ".").last.map(String.init) ?? "Properties"
        }
    }

    private func systems(_ node: Node, path: String) -> some View {
        let physical = node.component(RigidBody.type) != nil
        let brittle = node.component(Brittle.type) != nil
        let pieces = node.component(Brittle.type)?["pieces"].flatMap { Int(exactly: $0) } ?? 9
        func update(_ changed: Node) {
            session.change(.appearance(path: path, material: node.material, components: changed.components))
        }
        func remove(_ type: String) {
            var next = node
            next.components.removeAll { $0.type == type }
            update(next)
        }
        return Section("Simulation") {
            Toggle("Physical", isOn: Binding(get: { physical }, set: { value in
                if value { update(node.physical(mass: 0.65)) } else { remove(RigidBody.type) }
            }))
            if case .vase = node.geometry {
                Toggle("Breakable", isOn: Binding(get: { brittle }, set: { value in
                    if value { update(node.destructible(health: 60, pieces: 9)) } else { remove(Brittle.type) }
                }))
            }
            if brittle && physical {
                Picker("Damage", selection: Binding(get: { Durability(node: node) != nil }, set: { health in
                    update(health ? node.destructible(health: 60, pieces: pieces) :
                           node.destructible(energy: 0.61, pieces: pieces))
                })) {
                    Text("Single hit").tag(false)
                    Text("Health").tag(true)
                }
            } else if brittle { Text("Enable Physical for impacts.").font(.caption) }
        }
    }

    private var environment: some View {
        Section("Environment") {
            Button("Studio Softboxes") { session.attempt { session.change(.environment(try .softboxes())) } }
            Button("Load HDR…", action: importLighting)
            if let map = session.scene.environment {
                Text("Rotation · " + number(map.yaw * 180 / .pi, decimals: 0) + "°")
                inspectorSlider(value: Binding(get: { Double(map.yaw.remainder(dividingBy: 2 * .pi)) }, set: { value in
                    var next = map
                    next.yaw = Float(value)
                    session.change(.environment(next), group: session.sliderGroup("environment.yaw"))
                }), in: -Double.pi...Double.pi, onEditingChanged: { session.sliderEditing($0) })
                    .accessibilityLabel("Rotation")
                Text("Intensity · " + number(map.intensity))
                inspectorSlider(value: Binding(get: { Double(map.intensity) }, set: { value in
                    var next = map
                    next.intensity = Float(value)
                    session.change(.environment(next), group: session.sliderGroup("environment.intensity"))
                }), in: 0...max(4, Double(map.intensity)), onEditingChanged: { session.sliderEditing($0) })
                    .accessibilityLabel("Intensity")
                Button("Clear Lighting") { session.change(.environment(nil)) }
            }
        }
    }

    // SwiftUI resolves display colours to linear sRGB. Keep high dynamic
    // range emission energy and edit all three components in one operation.
    private func color(_ rgb: Vector3, path: String, emission: Bool = false) -> some View {
        let prefix = emission ? "material.emission." : "material."
        let scale = max(1, rgb.x, rgb.y, rgb.z)
        let tint = rgb / scale
        let binding = Binding<Color>(get: {
            Color(.sRGBLinear, red: Double(tint.x), green: Double(tint.y), blue: Double(tint.z))
        }, set: { value in
            guard session.path == path else { return }
            let resolved = value.resolve(in: environmentValues)
            let values = [resolved.linearRed, resolved.linearGreen, resolved.linearBlue]
            let edits = ["red", "green", "blue"].enumerated().map { i, channel -> Edit in
                let component = min(1, max(0, values[i])) * scale
                if session.recording {
                    return .key(path: path, target: .property(prefix + channel), time: session.elapsed, value: component)
                }
                return .set(path: path, field: prefix + channel, value: component)
            }
            // ColorPicker streams values during a spectrum drag. Keep all
            // channels and their keys together without intercepting taps.
            let field = path + "/" + prefix + (session.recording ? String(session.elapsed) : "base")
            let group = session.colorEdits.group(field, at: .now)
            if session.recording {
                session.cameraLane = false
                session.record(edits, group: group)
            } else {
                session.change(edits, group: group)
            }
        })
        return ColorPicker(emission ? "Glow Color" : "Base Color", selection: binding, supportsOpacity: false)
    }

    @ViewBuilder private func material(_ node: Node, path: String) -> some View {
        let paint = node.material
        let fields = node.properties
        Section("Material") {
            Menu {
                ForEach([ShakerMaterials.Material.clay, .porcelain, .oak, .walnut, .steel, .brass], id: \.name) { value in
                    Button(value.name) { session.change(.finish(path: path, change: .base(value))) }
                }
            } label: { Label(title(paint.name), systemImage: "paintpalette") }
            color(paint.base.color, path: path)
            controls(fields.filter {
                !["material.red", "material.green", "material.blue"].contains($0.id)
                && $0.id.hasPrefix("material.") && !$0.id.hasPrefix("material.layer.")
                && !$0.id.hasPrefix("material.emission.")
                && ($0.id != "material.frequency" || paint.pattern != .solid)
            })
        }
        Section("Finishes") {
            ForEach(Array(paint.layers.indices), id: \.self) { i in
                let id = "material.layer." + String(i)
                let keyed = session.editor.document.animation?.tracks.contains {
                    $0.path == path && $0.target == .property(id)
                } == true
                HStack {
                    controls(fields.filter { $0.id == id })
                    Menu {
                        Button("Move Up", systemImage: "arrow.up") {
                            session.change(.finish(path: path, change: .move(from: i, to: i - 1)))
                        }.disabled(i == 0)
                        Button("Move Down", systemImage: "arrow.down") {
                            session.change(.finish(path: path, change: .move(from: i, to: i + 1)))
                        }.disabled(i + 1 == paint.layers.count)
                        Button("Delete Finish", role: .destructive) {
                            session.change(.finish(path: path, change: .remove(i)))
                        }.disabled(keyed)
                    } label: {
                        Label("Layer Actions", systemImage: "ellipsis.circle")
                            .labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
                    }
                }
                if keyed { Text("Remove this layer’s keys before deleting it.").font(.caption) }
            }
            Menu("Add Finish") {
                ForEach(ShakerMaterials.Material.Finish.allCases, id: \.rawValue) { finish in
                    Button(finish.rawValue.capitalized) {
                        session.change(.finish(path: path, change: .append(.init(finish, amount: finish == .wet ? 1 : 0.5))))
                    }
                }
            }
        }
        Section("Emission") {
            color(paint.base.emission, path: path, emission: true)
            DisclosureGroup("High Dynamic Range") {
                controls(fields.filter { $0.id.hasPrefix("material.emission.") })
            }
        }
    }
}
#endif
