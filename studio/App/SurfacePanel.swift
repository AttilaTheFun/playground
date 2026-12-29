import Foundation
import ShakerAnimation
import ShakerDocument
import ShakerMaterials
import ShakerScene
import SwiftUI

extension Inspector {
    private func base(
        _ name: String, _ material: ShakerMaterials.Material, _ current: ShakerMaterials.Material, _ path: String
    ) -> some View {
        let c = material.base.color
        return Button(action: { session.change(.finish(path: path, change: .base(material))) }) {
            HStack(spacing: 6) {
                Circle().fill(
                    Color(
                        red: Double(c.x.squareRoot()), green: Double(c.y.squareRoot()),
                        blue: Double(c.z.squareRoot()))
                ).frame(width: 14, height: 14)
                Text(name).font(.system(size: 12, weight: .medium))
                    .foregroundColor(current.name == material.name ? Ink.accent : Ink.text)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 8).frame(height: 30)
            .background(current.name == material.name ? Ink.selected : Ink.raised).cornerRadius(5)
        }.buttonStyle(.plain)
    }

    private func palette(_ paint: ShakerMaterials.Material, path: String) -> some View {
        VStack(spacing: 5) {
            HStack(spacing: 5) {
                base("Clay", .clay, paint, path)
                base("Porcelain", .porcelain, paint, path)
            }
            HStack(spacing: 5) {
                base("Oak", .oak, paint, path)
                base("Walnut", .walnut, paint, path)
            }
            HStack(spacing: 5) {
                base("Steel", .steel, paint, path)
                base("Brass", .brass, paint, path)
            }
        }
    }

    private func add(_ label: String, _ finish: ShakerMaterials.Material.Finish, path: String, amount: Float)
        -> some View
    {
        Button(action: {
            session.change(.finish(path: path, change: .append(.init(finish, amount: amount))))
        }) {
            Text("+ " + label).font(.system(size: 11, weight: .semibold)).foregroundColor(Ink.text)
                .frame(maxWidth: .infinity).frame(height: 27).background(Ink.raised).cornerRadius(5)
        }.buttonStyle(.plain)
    }

    private func finishes(_ path: String) -> some View {
        VStack(spacing: 5) {
            HStack(spacing: 5) {
                add("Varnish", .varnish, path: path, amount: 0.8)
                add("Scuffs", .scratches, path: path, amount: 0.5)
                add("Dust", .dust, path: path, amount: 0.45)
            }
            HStack(spacing: 5) {
                add("Rust", .rust, path: path, amount: 0.55)
                add("Wet", .wet, path: path, amount: 1)
                add("Dirt", .dirt, path: path, amount: 0.5)
            }
        }
    }

    private func layer(_ i: Int, fields: [Field], count: Int, path: String) -> some View {
        let id = "material.layer." + String(i)
        let keyed =
            session.editor.document.animation?.tracks.contains {
                $0.path == path && $0.target == .property(id)
            } == true
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Text(String(i + 1) + (keyed ? "  ◆" : "")).font(.system(size: 12, design: .monospaced))
                    .foregroundColor(Ink.accent)
                Spacer()
                if i > 0 {
                    Action("↑") { session.change(.finish(path: path, change: .move(from: i, to: i - 1))) }
                }
                if i + 1 < count {
                    Action("↓") { session.change(.finish(path: path, change: .move(from: i, to: i + 1))) }
                }
                if !keyed {
                    Action("Delete") { session.change(.finish(path: path, change: .remove(i))) }
                }
            }
            if let field = fields.first(where: { $0.id == id }) { control(field) }
            if keyed {
                Text("Remove this layer’s keys before deleting it.").font(.system(size: 11)).foregroundColor(
                    Ink.muted)
            }
        }.padding(8).background(Ink.backdrop).cornerRadius(7)
    }

    func surfacePanel(_ node: Node, path: String) -> some View {
        let material = node.material
        let fields = node.properties
        return VStack(alignment: .leading, spacing: 11) {
            Text(material.name).font(.system(size: 18, weight: .semibold)).lineLimit(1)
            Header("Base material")
            palette(material, path: path)
            Header("Finishes · base first")
            finishes(path)
            ForEach(Array(material.layers.indices), id: \.self) { i in
                layer(i, fields: fields, count: material.layers.count, path: path)
            }
            Ink.separator.frame(height: 1)
            Header("Surface")
            ForEach(
                fields.filter {
                    $0.id.hasPrefix("material.") && !$0.id.hasPrefix("material.layer.")
                        && !$0.id.hasPrefix("material.emission.")
                        && ($0.id != "material.frequency" || material.pattern != .solid)
                }, id: \.id
            ) { field in control(field) }
            Ink.separator.frame(height: 1)
            Header("Emission")
            ForEach(fields.filter { $0.id.hasPrefix("material.emission.") }, id: \.id) { field in control(field) }
            Text("Use Path trace to light other objects from this surface.")
                .font(.system(size: 11)).foregroundColor(Ink.muted)
        }.padding(.bottom, 18)
    }
}
