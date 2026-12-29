import Foundation
import ShakerAutomation
import ShakerDocument
import ShakerGeometry
import ShakerOffline
import ShakerRendering
import ShakerScene
import SwiftUI

struct Placement {
    var asset: ModelAsset
    var style: ModelAsset.Style
}

extension Session {
    func beginPlacement(_ asset: ModelAsset, style: ModelAsset.Style) {
        playing = false
        if elapsed != 0 { seek(0) }
        tool = .orbit
        showingCode = false
        placement = Placement(asset: asset, style: style)
        status = "Tap a floor or table to place " + asset.title
    }
    func cancelPlacement() {
        placement = nil
        status = ""
    }

    func place(_ item: Placement, hit: Hit?, ray: Ray) throws {
        let anchor: Vector3
        if let hit {
            guard abs(hit.geometricNormal.y) > 0.7 && ray.direction.y < 0 else {
                status = "Choose an upward-facing surface"
                return
            }
            anchor = hit.position
        } else {
            guard ray.direction.y < -0.001, ray.origin.y > 0 else {
                status = "Aim down at the ground plane"
                return
            }
            anchor = ray.at(-ray.origin.y / ray.direction.y)
        }
        let node = try Catalog.place(item.asset, in: scene, at: anchor, style: item.style.id)
        try editor.apply([.add(parent: nil, node: node)])
        try editor.select(node.id)
        clearSimulation()
        try refresh()
        placement = nil
        tool = .move
        status = "Placed " + item.asset.title + "  ·  " + item.style.title
    }

    func restyle(_ path: String, style: String) {
        attempt {
            guard let node = scene.node(at: path) else { throw SceneError.missingNode(path) }
            let edit = try Catalog.restyle(node, path: path, style: style, in: models)
            playing = false
            elapsed = 0
            try editor.apply([edit])
            clearSimulation()
            try refresh()
            status = "Changed finish  ·  Custom materials kept"
        }
    }
}

struct AssetBrowser: View {
    let session: Session
    @Binding var shown: Bool
    var compact = false
    @State private var choice = 0
    @State private var finish = 0
    #if os(iOS) || os(macOS)
    @State private var image: SwiftUI.Image?
    #else
    @State private var image: URL?
    #endif
    @State private var detail = ""
    @State private var fault = ""
    private var asset: ModelAsset { session.models.assets[choice] }
    private var style: ModelAsset.Style { asset.styles[finish] }
    var body: some View {
        #if os(iOS) || os(macOS)
        Form {
            Section {
                Picker("Model", selection: Binding(get: { choice }, set: { finish = 0; choice = $0 })) {
                    ForEach(session.models.assets.indices, id: \.self) { index in
                        Text(session.models.assets[index].title).tag(index)
                    }
                }
                Picker("Finish", selection: $finish) {
                    ForEach(asset.styles.indices, id: \.self) { index in
                        Text(asset.styles[index].title).tag(index)
                    }
                }
            }
            Section(asset.module) {
                Group {
                    if let image {
                        image.resizable().scaledToFit()
                    } else if !fault.isEmpty { Text(fault) }
                    else { ProgressView() }
                }.frame(maxWidth: .infinity, minHeight: 140)
                    .task(id: asset.id + "/" + style.id) { await render(asset, style) }
                Text(detail).font(.caption).foregroundStyle(.secondary)
                Text("import " + asset.module + "\n" + style.expression)
                    .font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                Button("Place " + asset.title) {
                    session.beginPlacement(asset, style: style)
                    shown = false
                }.buttonStyle(.borderedProminent)
            }
        }.formStyle(.grouped)
        #else
        if compact {
            VStack(spacing: 16) {
                Button("Close") { shown = false }
                Picker("Model", selection: Binding(get: { choice }, set: { finish = 0; choice = $0 })) {
                    ForEach(0..<session.models.assets.count, id: \.self) { i in
                        Text(session.models.assets[i].title).tag(i)
                    }
                }
                Picker("Finish", selection: $finish) {
                    ForEach(0..<asset.styles.count, id: \.self) { i in Text(asset.styles[i].title).tag(i) }
                }
                Group {
                    if let image {
                        AsyncImage(url: image) { $0.resizable().frame(width: 240, height: 150) }
                            placeholder: { ProgressView() }
                    } else { Text(fault.isEmpty ? detail : fault) }
                }.frame(height: 150).task(id: asset.id + "/" + style.id) { await render(asset, style) }
                Button("Place " + asset.title) { session.beginPlacement(asset, style: style); shown = false }
            }.padding(12)
        } else {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Header("Asset library")
                Spacer()
                Action("Close") { shown = false }
            }
            HStack(alignment: .top, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    Header(asset.module).padding(.bottom, 6)
                    ForEach(0..<session.models.assets.count, id: \.self) { index in
                        let entry = session.models.assets[index]
                        Button {
                            finish = 0
                            choice = index
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(entry.title).font(.system(size: 13, weight: .semibold))
                                Text(entry.symbol + "()").font(.system(size: 11, design: .monospaced))
                                    .foregroundColor(Ink.muted)
                            }.frame(width: 151, alignment: .leading).padding(10)
                                .background(choice == index ? Ink.selected : Ink.raised).cornerRadius(7)
                        }.buttonStyle(.plain)
                    }
                }
                VStack(alignment: .leading, spacing: 10) {
                    ZStack {
                        Ink.raised
                        if let image {
                            AsyncImage(url: image) { picture in
                                picture.resizable().frame(width: 384, height: 240)
                            } placeholder: {
                                ProgressView()
                            }
                        } else if fault.isEmpty {
                            ProgressView()
                        } else {
                            Text(fault).foregroundColor(Ink.amber)
                        }
                    }.frame(width: 384, height: 240).clipped().cornerRadius(9)
                        .task(id: asset.id + "/" + style.id) { await render(asset, style) }
                    Text(detail).font(.system(size: 11, design: .monospaced)).foregroundColor(Ink.muted)
                    HStack(spacing: 6) {
                        ForEach(0..<asset.styles.count, id: \.self) { index in
                            Action(asset.styles[index].title, active: finish == index) { finish = index }
                        }
                        Spacer()
                        Action("Place", prominent: true) {
                            session.beginPlacement(asset, style: style)
                            shown = false
                        }
                    }
                    Text("import " + asset.module + "\n" + style.expression)
                        .font(.system(size: 12, design: .monospaced)).foregroundColor(Ink.accent)
                        .frame(width: 384, alignment: .leading)
                }.frame(width: 384)
            }
        }.padding(20).frame(width: 620).background(Ink.panel).cornerRadius(14).foregroundColor(Ink.text)
        }
        #endif
    }

    @MainActor private func render(_ asset: ModelAsset, _ style: ModelAsset.Style) async {
        image = nil
        fault = ""
        detail = "Rendering preview…"
        do {
            try await Task.sleep(nanoseconds: 40_000_000)
            var scene = Catalog.studio()
            let node = try Catalog.place(asset, in: scene, at: .zero, style: style.id)
            scene.roots.append(node)
            let frame = try Frame(scene)
            guard var view = frame.focus(node.id, from: scene.camera, aspect: 1.6) else {
                throw SceneError.invalidNode(node.id)
            }
            // Fit every projected vertex with a margin for the silhouette.
            // Long tabletops need less distance than upright lamps.
            let objects = frame.objects.filter { $0.path == node.id || $0.path.hasPrefix(node.id + "/") }
            let forward = view.forward
            let right = view.right
            let up = view.vertical
            let extent = tan(view.verticalFOV / 2) * 0.82
            var distance: Float = 0.05
            for object in objects {
                for vertex in object.mesh.vertices {
                    let point = object.basis.point(vertex.position) - view.target
                    let size = max(abs(dot(point, right)) / 1.6, abs(dot(point, up)))
                    distance = max(distance, size / extent - dot(point, forward))
                }
            }
            view.eye = view.target - forward * distance
            let options = RenderOptions(width: 336, height: 210, samples: 2, bounces: 0, exposure: 0.9, workers: 2)
            let renderer = try Renderer(frame, options: options)
            let result = try await renderer.render(camera: view)
            try Task.checkCancellation()
            detail =
                String(objects.count) + " meshes   ·   " + String(objects.reduce(0) { $0 + $1.mesh.triangleCount })
                + " triangles"
            #if os(iOS) || os(macOS)
            image = SwiftUI.Image(previewPNG: result.png())
            #else
            image = URL(string: "data:image/png;base64," + result.png().base64EncodedString())
            #endif
        } catch is CancellationError { return } catch { fault = String(describing: error) }
    }
}
