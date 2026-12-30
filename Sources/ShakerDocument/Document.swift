import Foundation
import ShakerAnimation
import ShakerGeometry
import ShakerMaterials
import ShakerScene

public struct Document: Equatable, Codable, Sendable {
    public static let currentVersion = 1
    public private(set) var version: Int
    public var scene: Scene
    public var animation: Clip?
    /// Editable source files keyed by project-relative name. Opening a
    /// document never evaluates these files.
    public var sources: [String: String]
    /// Unbuilt editor buffers. These never replace the source used for the
    /// current mesh, even if a draft contains a compiler error.
    public var drafts: [String: String]?
    /// Value produced by the last successful scene program, before inspector
    /// edits. Older files have no baseline and acquire one on the next build.
    public fileprivate(set) var generatedScene: Scene?

    public init(_ scene: Scene, animation: Clip? = nil, sources: [String: String] = [:]) {
        version = Self.currentVersion
        self.scene = scene
        self.animation = animation
        self.sources = sources
        if sources["Scene.swift"] != nil { generatedScene = scene }
    }

    /// Keep paths distinct even when two folders have the same filename.
    /// Include draft-only files without replacing the last successful source.
    public var swiftPaths: [String] {
        var paths = Set(sources.keys)
        if let drafts { paths.formUnion(drafts.keys) }
        return paths.filter { $0.lowercased().hasSuffix(".swift") }.sorted()
    }

    public func validate() throws {
        guard version == Self.currentVersion else { throw SceneError.invalidDocument }
        for name in Set(sources.keys).union((drafts ?? [:]).keys) {
            guard !name.contains("\\"), !name.contains("\0"),
                !name.split(separator: "/", omittingEmptySubsequences: false).contains(where: {
                    $0.isEmpty || $0 == "." || $0 == ".."
                })
            else { throw SceneError.invalidDocument }
        }
        try scene.validate()
        if let generatedScene, generatedScene != scene { try generatedScene.validate() }
        try animation?.validate(for: scene)
    }

    /// Also resolve the topology of hidden objects before accepting a file.
    public func preflight() throws {
        try validate()
        var levels: [Geometry: Int] = [:]
        func collect(_ value: Scene) {
            value.visit { _, node in
                if let g = node.geometry {
                    levels[g] = max(node.subdivision, levels[g] ?? 0)
                }
            }
        }
        collect(scene)
        if let generatedScene, generatedScene != scene { collect(generatedScene) }
        for (g, count) in levels {
            _ = try g.mesh().subdivided(levels: count)
        }
    }

    public func pose(at time: Float, looping: Bool = false) throws -> Scene {
        try animation?.pose(scene, at: time, looping: looping) ?? scene
    }

    /// A single portable filename component, leaving room for an extension.
    public var exportName: String {
        let forbidden = CharacterSet(charactersIn: "/\\:?*<>|\"").union(.controlCharacters)
        let pieces = scene.name.components(separatedBy: forbidden)
        var name = ""
        for character in pieces.joined(separator: " ").split(whereSeparator: { $0.isWhitespace }).joined(separator: " ") {
            guard name.utf8.count + character.utf8.count <= 160 else { break }
            name.append(character)
        }
        name = name.trimmingCharacters(in: CharacterSet(charactersIn: " ."))
        return name.isEmpty ? "Scene" : name
    }

    public func encoded() throws -> Data {
        try preflight()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    public static func read(_ data: Data) throws -> Document {
        guard data.count <= 64 * 1024 * 1024 else { throw SceneError.budgetExceeded }
        let value = try JSONDecoder().decode(Self.self, from: data)
        try value.preflight()
        return value
    }
}

/// Structured operations shared by the inspector and automation clients.
/// A batch applies in order against a private candidate document.
public enum Edit: Equatable, Codable, Sendable {
    case set(path: String, field: String, value: Float)
    case appearance(path: String, material: Material, components: [Component])
    case finish(path: String, change: FinishEdit)
    case transform(path: String, transform: Transform)
    case rename(path: String, name: String)
    case hide(path: String, hidden: Bool)
    case add(parent: String?, node: Node)
    case replace(path: String, node: Node)
    case remove(path: String)
    case source(file: String, swift: String)
    case rebuild(scene: Scene, swift: String)
    case reconcile(scene: Scene, swift: String)
    case camera(Camera)
    case environment(EnvironmentMap?)
    case animate(Clip?)
    case key(path: String, target: Track.Target, time: Float, value: Float?)
    case keyCamera(time: Float, camera: Camera?)

    public func apply(to document: inout Document) throws {
        switch self {
        case .set(let path, let field, let value):
            try document.scene.edit(path) { node in
                try node.setProperty(field, to: value)
                if field.hasPrefix("geometry."), node.subdivision > 0 { _ = try node.mesh() }
            }
        case .finish(let path, let change): try change.apply(path, to: &document)
        case .appearance(let path, let material, let components):
            try document.scene.edit(path) { node in
                node.material = material
                node.components = components
            }
        case .transform(let path, let transform):
            try document.scene.edit(path) { $0.transform = transform }
        case .rename(let path, let name):
            try document.scene.edit(path) { $0.name = name }
        case .hide(let path, let hidden):
            try document.scene.edit(path) { $0.hidden = hidden }
        case .add(let parent, let node):
            if let parent {
                try document.scene.edit(parent) { $0.children.append(node) }
            } else {
                document.scene.roots.append(node)
            }
        case .replace(let path, let node):
            try document.scene.edit(path) { old in
                guard old.id == node.id else { throw SceneError.invalidNode(node.id) }
                old = node
            }
        case .remove(let path):
            guard let node = document.scene.node(at: path) else { throw SceneError.missingNode(path) }
            if let last = path.lastIndex(of: "/") {
                try document.scene.edit(String(path[..<last])) {
                    $0.children.removeAll { $0.id == node.id }
                }
            } else {
                document.scene.roots.removeAll { $0.id == node.id }
            }
        case .reconcile(let scene, let source):
            let resolved = try document.reconciling(scene, source: source)
            try Edit.rebuild(scene: scene, swift: source).apply(to: &document)
            document.scene = resolved
        case .rebuild(let scene, let source):
            document.generatedScene = scene
            document.scene = scene
            document.sources["Scene.swift"] = source
            document.drafts?["Scene.swift"] = nil
        case .source(let file, let swift):
            document.sources[file] = swift
        case .environment(let map): document.scene.environment = map
        case .camera(let camera): document.scene.camera = camera
        case .animate(let clip): document.animation = clip
        case .key(let path, let target, let time, let value):
            guard var clip = document.animation else { throw SceneError.invalidField("animation") }
            try clip.key(path: path, target: target, time: time, value: value, in: document.scene)
            document.animation = clip
        case .keyCamera(let time, let value):
            guard var clip = document.animation else { throw SceneError.invalidField("animation") }
            try clip.keyCamera(at: time, camera: value, in: document.scene)
            document.animation = clip
        }
    }
}

public struct Editor: Sendable {
    private struct Snapshot: Sendable {
        var document: Document
        var selection: String?
    }
    private var state: Snapshot
    private var past: [Snapshot] = []
    private var future: [Snapshot] = []
    private var group: String?
    private let limit: Int

    // Undo and redo advance the preview revision even when they restore
    // saved content. The save point is independent of history and selection.
    private var saved: Document
    public var hasUnsavedChanges: Bool { document != saved }

    public mutating func markSaved() {
        saved = document
        endGesture()
    }

    public private(set) var revision: UInt64 = 0
    public var canUndo: Bool { !past.isEmpty }
    public var canRedo: Bool { !future.isEmpty }
    public var document: Document { state.document }
    public var selection: String? { state.selection }
    public var selected: Node? { selection.flatMap(document.scene.node(at:)) }

    public init(_ document: Document, historyLimit: Int = 100) throws {
        try document.preflight()
        saved = document
        state = Snapshot(document: document, selection: nil)
        limit = max(0, historyLimit)
    }

    public mutating func select(_ path: String?) throws {
        if let path, document.scene.node(at: path) == nil { throw SceneError.missingNode(path) }
        state.selection = path
        endGesture()
    }

    /// Pass a common identifier for successive updates during one drag.
    /// End the gesture on release so the next drag gets its own undo entry.
    public mutating func apply(_ edits: [Edit], group id: String? = nil) throws {
        var next = document
        for edit in edits { try edit.apply(to: &next) }
        try next.validate()
        // Only added geometry and subdivision need arbitrary mesh validation.
        // Scalar edits validate the vase parameters while changing them.
        if edits.contains(where: {
            if case .add = $0 { return true }
            if case .replace = $0 { return true }
            if case .rebuild = $0 { return true }
            if case .reconcile = $0 { return true }
            return false
        }) {
            try next.preflight()
        }
        guard next != document else { return }
        if limit > 0 && (id == nil || group != id) {
            past.append(state)
            if past.count > limit { past.removeFirst() }
        }
        group = id
        future.removeAll()
        state.document = next
        if selected == nil { state.selection = nil }
        revision &+= 1
    }

    public mutating func endGesture() { group = nil }

    public mutating func undo() {
        guard let previous = past.popLast() else { return }
        future.append(state)
        state = previous
        revision &+= 1
        endGesture()
    }

    public mutating func redo() {
        guard let next = future.popLast() else { return }
        past.append(state)
        state = next
        revision &+= 1
        endGesture()
    }
}
