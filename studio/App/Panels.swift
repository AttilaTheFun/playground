import Destruction
import Foundation
import Physics
import ShakerAnimation
import ShakerDocument
import ShakerGeometry
import ShakerMaterials
import ShakerScene
import SwiftUI

struct Branch {
    let path: String
    let node: Node
    let depth: Int
    let animated: Bool
    let animatedChildren: Bool
    var animationLabel: String { animated ? "Animated" : "Contains animated objects" }
    var icon: String {
        if node.light != nil { return "☼" }
        if node.geometry == nil { return "▤" }
        if case .vase = node.geometry { return "◈" }
        return "◇"
    }
}

struct Hierarchy: View {
    let session: Session
    @State private var adding = false
    var rows: [Branch] {
        let animated = Set(session.editor.document.animation?.tracks.map(\.path) ?? [])
        var groups = Set<String>()
        for path in animated {
            var parent = path[...]
            while let split = parent.lastIndex(of: "/") {
                parent = parent[..<split]
                groups.insert(String(parent))
            }
        }
        var result: [Branch] = []
        func visit(_ list: [Node], _ prefix: String, _ depth: Int) {
            for node in list {
                let path = prefix + node.id
                result.append(Branch(path: path, node: node, depth: depth, animated: animated.contains(path),
                                     animatedChildren: groups.contains(path)))
                if session.expanded.contains(path) { visit(node.children, path + "/", depth + 1) }
            }
        }
        visit(session.scene.roots, "", 0)
        return result
    }

    private func row(_ item: Branch) -> some View {
        let selected = item.path == session.path
        let open = session.expanded.contains(item.path)
        return HStack(spacing: 5) {
            if item.node.children.isEmpty {
                Color.clear.frame(width: 13)
            } else {
                Button(open ? "⌄" : "›") {
                    if open { session.expanded.remove(item.path) } else { session.expanded.insert(item.path) }
                }.buttonStyle(.plain).frame(width: 13)
            }
            Button {
                session.select(item.path)
            } label: {
                HStack(spacing: 8) {
                    Text(item.icon).foregroundColor(item.node.light != nil ? Ink.amber : Ink.accent)
                    if item.animated || item.animatedChildren {
                        Text(item.animated ? "◆" : "◇").foregroundColor(Ink.amber)
                            .accessibilityLabel(item.animationLabel)
                    }
                    Text(item.node.name).font(.system(size: 13, weight: selected ? .semibold : .regular))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            Button(item.node.hidden ? "○" : "◉") {
                session.change(.hide(path: item.path, hidden: !item.node.hidden))
            }.buttonStyle(.plain).font(.system(size: 12)).foregroundColor(Ink.muted)
        }.foregroundColor(item.node.hidden ? Ink.muted : selected ? Ink.accent : Ink.text)
            .padding(.leading, CGFloat(item.depth * 11 + 4)).padding(.trailing, 10)
            .frame(height: 32).background(selected ? Ink.selected : Color.clear).cornerRadius(6)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Header("Hierarchy")
                Spacer()
                Action(adding ? "Close" : "+ Add", active: adding) { adding.toggle() }
            }.padding(.horizontal, 7)
            if adding {
                HStack(spacing: 5) {
                    Action("Box") {
                        session.add(.box(size: [0.24, 0.24, 0.24], bevel: 0.014), name: "Box")
                        adding = false
                    }
                    Action("Orb") {
                        session.add(.sphere(radius: 0.13), name: "Orb")
                        adding = false
                    }
                    Action("Vase") {
                        session.add(.vase(Vase()), name: "Vase")
                        adding = false
                    }
                }
            }
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(rows, id: \.path) { item in row(item) }
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            Ink.separator.frame(height: 1)
            VStack(alignment: .leading, spacing: 9) {
                Header("View controls")
                Text(session.tool == .shoot ? "Drag to orbit  ·  Tap to fire" : "Drag to orbit  ·  Tap to select")
                    .font(.system(size: 12)).foregroundColor(Ink.muted)
            }.padding(8)
        }.padding(.horizontal, 9).padding(.vertical, 12).background(Ink.panel)
    }
}

struct Inspector: View {
    let session: Session
    @State private var editingSurface = false
    private func range(_ field: Field) -> ClosedRange<Double> {
        let limit: Float
        switch field.id {
        case "geometry.height": limit = 0.9
        case "geometry.wall": limit = 0.02
        case "geometry.base", "geometry.neck", "geometry.bulge": limit = 0.21
        case "system.Physics.Launch.tick": return 0...Double(max(field.value, 240))
        case "system.Physics.RigidBody.mass": limit = 10
        case "system.Destruction.Brittle.health": limit = 200
        case "system.Destruction.Brittle.energy": limit = 5
        case "material.frequency": limit = 12
        case "material.emission.red", "material.emission.green", "material.emission.blue": limit = 16
        case "light.intensity": limit = 16
        case "light.radius": limit = 2
        default: limit = field.maximum
        }
        if field.id.hasPrefix("system.Physics.Launch.") {
            return Double(min(-10, field.value))...Double(max(10, field.value))
        }
        return Double(field.minimum)...Double(max(field.value, min(field.maximum, limit)))
    }

    func control(_ f: Field, input: Bool = false) -> some View {
        #if os(iOS) || os(macOS)
        let label = f.id == "system.Physics.RigidBody.bounce" ? "Bounciness" :
            f.label.prefix(1).uppercased() + f.label.dropFirst()
        #endif
        let digits = f.step >= 1 ? 0 : f.unit == "m" ? 3 : 2
        let display = input ? session.suggestedInputs[f.id] ?? f.value : f.value
        let value = number(display, decimals: digits)
        return VStack(alignment: .leading, spacing: 2) {
            HStack {
                #if os(macOS) || os(iOS)
                Text(label)
                #else
                Text(f.label).font(.system(size: 12))
                #endif
                Spacer()
                Text(value + (f.unit.isEmpty ? "" : " " + f.unit))
                    #if os(macOS) || os(iOS)
                    .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                    #else
                    .font(.system(size: 11, weight: .medium, design: .monospaced)).foregroundColor(Ink.accent)
                    #endif
            }
            if f.maximum > f.minimum && (!input || session.inputsReady)
                && f.id != "system.Destruction.Brittle.damage"
                && (session.finishApproved || !f.id.hasPrefix("system.Shaker.FinishInputs."))
                && !(session.frozenProfile && f.id.hasPrefix("geometry."))
            {
                inspectorSlider(
                    value: Binding(
                        get: { Double(display) },
                        set: { newValue in
                            var v = Float(newValue)
                            if f.step > 0 { v = f.minimum + ((v - f.minimum) / f.step).rounded() * f.step }
                            if input { session.adjust(f, value: v) } else { session.set(f.id, to: v) }
                        }), in: input ? Double(f.minimum)...Double(f.maximum) : range(f),
                    step: Double(f.step), onEditingChanged: { session.sliderEditing($0) }
                )
                .tint(Ink.accent)
                #if os(macOS) || os(iOS)
                .accessibilityLabel(label)
                .accessibilityValue(value + " " + f.unit)
                #endif
            }
        }
    }

    private func properties(_ node: Node, _ path: String) -> some View {
        var fields = node.properties
        if let index = fields.firstIndex(where: { $0.id == "system.Destruction.Brittle.damage" }),
            let authored = Durability(node: node)
        {
            fields[index].value =
                session.presented.node(at: path).flatMap(Durability.init(node:))?.damage ?? authored.health
        }
        let shape = fields.filter { $0.id.hasPrefix("geometry.") }
        return VStack(alignment: .leading, spacing: 13) {
            Text(node.name).font(.system(size: 18, weight: .semibold)).lineLimit(1)
            if let reference = node.asset, let asset = try? session.models.asset(reference.id) {
                Header(asset.id)
                HStack(spacing: 3) {
                    ForEach(asset.styles, id: \.id) { style in
                        Action(style.title, active: style.id == reference.style) {
                            session.restyle(path, style: style.id)
                        }
                    }
                }
            }
            Header("Position  /  m")
            HStack(spacing: 5) {
                ForEach(0..<3, id: \.self) { axis in
                    HStack(spacing: 4) {
                        Text(["X", "Y", "Z"][axis]).foregroundColor(Ink.axis(axis))
                        Text(number(node.transform.position[axis]))
                    }.font(.system(size: 11, weight: .medium, design: .monospaced))
                        .frame(maxWidth: .infinity).frame(height: 29).background(Ink.raised).cornerRadius(5)
                }
            }
            if session.editor.document.animation == nil && node.geometry != nil && path == node.id
                && node.component(StaticCollider.type) == nil && node.component(Launch.type) == nil
            {
                systems(node, path: path)
            }
            if node.component("Shaker.FinishInputs") != nil {
                Ink.separator.frame(height: 1)
                Header("Swift inputs")
                if !session.finishApproved {
                    Text("Build Finish.swift to enable inputs.").font(.system(size: 12)).foregroundColor(Ink.muted)
                }
                ForEach(fields.filter { $0.id.hasPrefix("system.Shaker.FinishInputs.") }, id: \.id) { f in
                    control(f)
                }
            }
            if !shape.isEmpty {
                Ink.separator.frame(height: 1)
                Header("Profile")
                if session.frozenProfile {
                    Text("Saved shape. Build Radius.swift to edit this profile.").font(.system(size: 12))
                        .foregroundColor(Ink.muted)
                }
                ForEach(shape, id: \.id) { f in control(f) }
            }
            if node.geometry != nil {
                Ink.separator.frame(height: 1)
                Header("Material")
                HStack(spacing: 9) {
                    let c = node.material.base.color
                    Circle().fill(
                        Color(
                            red: Double(c.x.squareRoot()), green: Double(c.y.squareRoot()),
                            blue: Double(c.z.squareRoot()))
                    )
                    .frame(width: 23, height: 23)
                    Text(node.material.name).font(.system(size: 13, weight: .medium))
                }
                ForEach(
                    fields.filter {
                        $0.id == "material.roughness" || $0.id == "material.metallic"
                            || $0.id.hasPrefix("material.layer.")
                    }, id: \.id
                ) { f in control(f) }
            }
            if node.light != nil {
                Header("Light")
                ForEach(fields.filter { $0.id.hasPrefix("light.") }, id: \.id) { f in control(f) }
            }
            ForEach(node.components.filter { $0.type != "Shaker.FinishInputs" }, id: \.type) { component in
                Ink.separator.frame(height: 1)
                Header(component.type)
                ForEach(fields.filter { $0.id.hasPrefix("system." + component.type + ".") }, id: \.id) { f in
                    control(f)
                }
            }
            Ink.separator.frame(height: 1)
            Action("Remove") { session.change(.remove(path: path)) }
        }
    }

    private func systems(_ node: Node, path: String) -> some View {
        let physical = node.component(RigidBody.type) != nil
        let brittle = node.component(Brittle.type) != nil
        let pieces = node.component(Brittle.type)?["pieces"].flatMap { Int(exactly: $0) } ?? 9
        let cumulative = Durability(node: node) != nil
        func update(_ result: Node) {
            session.change(.appearance(path: path, material: node.material, components: result.components))
        }
        func remove(_ type: String) {
            var next = node
            next.components.removeAll { $0.type == type }
            update(next)
        }
        return VStack(alignment: .leading, spacing: 6) {
            Header("Systems")
            HStack(spacing: 4) {
                Action("Physical", active: physical) {
                    if physical { remove(RigidBody.type) } else { update(node.physical(mass: 0.65)) }
                }
                if case .vase = node.geometry {
                    Action("Breakable", active: brittle) {
                        if brittle {
                            remove(Brittle.type)
                        } else {
                            update(node.destructible(health: 60, pieces: 9))
                        }
                    }
                }
            }
            if brittle && !physical {
                Text("Enable Physical for impacts.").font(.system(size: 11)).foregroundColor(Ink.muted)
            } else if brittle {
                HStack(spacing: 4) {
                    Action("Single hit", active: !cumulative) {
                        if cumulative { update(node.destructible(energy: 0.61, pieces: pieces)) }
                    }
                    Action("Health", active: cumulative) {
                        if !cumulative { update(node.destructible(health: 60, pieces: pieces)) }
                    }
                }
            }
        }
    }

    private var lighting: some View {
        VStack(alignment: .leading, spacing: 8) {
            Ink.separator.frame(height: 1)
            Header("Environment")
            HStack {
                Action("Softboxes") {
                    session.attempt { session.change(.environment(try .softboxes())) }
                }
                Action("Load HDR") { session.importLighting() }
            }
            if let map = session.editor.document.scene.environment {
                Text("Rotation  " + number(map.yaw * 180 / .pi, decimals: 0) + "°").font(.system(size: 12))
                inspectorSlider(
                    value: Binding(
                        get: { Double(map.yaw.remainder(dividingBy: 2 * .pi)) },
                        set: { value in
                            var next = map
                            next.yaw = Float(value)
                            session.change(.environment(next), group: session.sliderGroup("environment.yaw"))
                        }), in: -Double.pi...Double.pi, onEditingChanged: { session.sliderEditing($0) }
                )
                Text("Intensity  " + number(map.intensity)).font(.system(size: 12))
                inspectorSlider(
                    value: Binding(
                        get: { Double(map.intensity) },
                        set: { value in
                            var next = map
                            next.intensity = Float(value)
                            session.change(.environment(next), group: session.sliderGroup("environment.intensity"))
                        }), in: 0...max(4, Double(map.intensity)),
                    onEditingChanged: { session.sliderEditing($0) })
                Action("Clear lighting") { session.change(.environment(nil)) }
            }
        }.padding(.vertical, 12)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Header("Inspector")
                Spacer()
                if session.node?.geometry != nil {
                    Action(editingSurface ? "Object" : "Paint", active: editingSurface) { editingSurface.toggle() }
                }
            }.frame(height: 49)
            if editingSurface, let node = session.node, let path = session.path, node.geometry != nil {
                ScrollView { surfacePanel(node, path: path) }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if let inputs = session.scene.inputs, !inputs.isEmpty {
                            Header("Scene inputs")
                            if !session.inputsReady {
                                Text("Build Scene.swift to enable inputs.").font(.system(size: 12))
                                    .foregroundColor(
                                        Ink.muted)
                            }
                            ForEach(inputs, id: \.id) { field in control(field, input: true) }
                            Ink.separator.frame(height: 1)
                        }
                        if let node = session.node, let path = session.path {
                            properties(node, path)
                        } else {
                            Text("Select an object").foregroundColor(Ink.muted)
                        }
                        if session.editor.document.animation == nil {
                            Ink.separator.frame(height: 1)
                            Header("Animation")
                            Action("Create clip") { session.newAnimation() }
                            if session.hasPhysics {
                                Text("Keyframes replace physics playback. Undo restores the simulation.")
                                    .font(.system(size: 11)).foregroundColor(Ink.muted)
                            }
                        }
                        lighting
                    }.padding(.bottom, 22)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }.padding(.horizontal, 16).background(Ink.panel)
    }
}
