import Foundation
import ShakerMedia
import Testing

struct TraceRecipeTests {
    private let ink = TraceSettings(smoothing: 0, minimumArea: 1)
    private let patch = VectorImage(width: 8, height: 7, paths: [
        VectorPath(fill: 0x1632DA, commands: [.move(1, 4), .line(3, 4), .quad(7, 1, 6, 5), .line(1, 5), .close]),
    ])

    @Test func reopenWithEarlierAndLaterStagesPreservesTheirOrder() throws {
        let original = ImageRecipe(source: .vector(patch), effects: [.mirror])
        let live = try original.tracing(ink, at: 1)
        let chain = try live.replacing(effects: live.effects + [.invert])
        let edited = try chain.tracing(.init(threshold: 0.8), at: 1)
        #expect(try edited.beforeEffect(at: 1).render() == original.render())
        #expect(edited.effects == [.mirror, .trace(.init(threshold: 0.8)), .invert])
        #expect(!edited.keepsModel)
        #expect(try edited.vectorImage() == nil)
        #expect(try original.tracing(ink, at: 0).effects == [.trace(ink), .mirror])
        #expect(throws: MediaFailure.invalidEffect) { try chain.tracing(ink, at: chain.effects.count + 1) }
        #expect(throws: MediaFailure.invalidEffect) { try chain.tracing(ink, at: -1) }
        #expect(throws: MediaFailure.frozen) { try chain.freeze().tracing(ink, at: 1) }
    }

    @Test func editAnchorsAndControlPointsWithoutRetainingTheOriginalImage() throws {
        let control = VectorHandle(path: 0, command: 2, control: true)
        #expect(patch.nearestHandle(to: [6.9, 1.3]) == control)
        let edited = try patch.moving(control, to: [6.75, 2])
        #expect(edited.paths[0].commands[2] == .quad(6.75, 2, 6, 5))
        #expect(control.position(in: patch) == [7, 1])
        #expect(throws: TraceFailure.vector) { try patch.moving(control, to: [9, 1]) }
        #expect(throws: TraceFailure.vector) { try patch.moving(.init(path: -1, command: 0), to: [0, 0]) }
        #expect(throws: TraceFailure.vector) { try patch.moving(.init(path: 0, command: 4), to: [0, 0]) }
        let closed = VectorImage(width: 5, height: 5, paths: [
            .init(fill: 0x03072B, commands: [.move(2, 2), .line(1, 4), .quad(3, 4, 2, 2), .close])
        ])
        let start = VectorHandle(path: 0, command: 0), end = VectorHandle(path: 0, command: 2)
        #expect(closed.nearestHandle(to: [2, 2], preferring: end) == end)
        let moved = try closed.moving(end, to: [3, 1])
        #expect(start.position(in: moved) == [3, 1])
        #expect(try moved.moving(start, to: [2, 2]) == closed)
    }

    @Test func draggingWhereFourShapesMeetMovesTheVisibleHandle() throws {
        let pixels = try RGBImage(width: 2, height: 2, pixels: [
            255, 0, 0, 0, 255, 0,
            0, 0, 255, 255, 255, 0
        ])
        let drawing = try TraceSettings(colors: 4, minimumArea: 1).trace(pixels)
        let selected = try #require(drawing.nearestHandle(to: [0, 0]))
        #expect(selected.path == 0)
        #expect(drawing.nearestHandle(to: [1, 1])?.path == 3)
        let center = try #require(drawing.nearestHandle(to: [1, 1], preferring: selected))
        #expect(center.path == selected.path)
        let moved = try drawing.moving(center, to: [0.5, 0.5])
        #expect(moved.paths.dropFirst() == drawing.paths.dropFirst())
        #expect(drawing.nearestHandle(to: [2, 2], preferring: selected)?.path == 3)
    }

    @Test func liveAndFrozenPathsKeepTheBitmapUntilFlattening() throws {
        let path = "Resources/Graphics/Badge.bmp"
        let original = try RGBImage(width: 3, height: 1, pixels: [0, 0, 0, 250, 251, 252, 255, 255, 255])
        let live = try ImageRecipe(source: .resource(path), effects: [.mirror, .trace(ink)])
            .resolving { _ in original.bmp() }
        let vector = try #require(try live.vectorImage())
        #expect(try live.render().pixels == [255, 255, 255, 255, 255, 255, 0, 0, 0])
        #expect(try live.render() == vector.render())
        let code = try MediaDocument.image(live).swiftSource()
        #expect(code.contains(".trace(TraceSettings("))
        #expect(!code.contains("VectorPath"))
        let frozen = try live.freeze()
        #expect(frozen.frozen == .vector(vector))
        #expect(frozen.resourcePaths == [path])
        #expect(frozen.unfreeze() == live)
        #expect(try frozen.vectorImage() == vector)
        #expect(throws: MediaFailure.frozen) { try frozen.replacing(effects: []) }
        let flat = try frozen.flatten()
        #expect(try flat == live.flatten())
        #expect(flat.effects.isEmpty && !flat.isFrozen)
        #expect(flat.resourcePaths.isEmpty)
        #expect(flat.source == .vector(vector))
        #expect(flat.keepsModel)
        let flatCode = try MediaDocument.image(flat).swiftSource()
        #expect(flatCode.contains("VectorPath(fill: 0x000000"))
        #expect(!flatCode.contains(".bmp"))
        #expect(!flatCode.contains("base64"))
        for recipe in [live, frozen, flat] {
            let saved = try MediaDocument.image(recipe).swiftSource()
            let restored = try MediaDocument(swiftSource: saved, resolving: { _ in original.bmp() })
            #expect(restored == .image(recipe))
            #expect(try restored.swiftSource() == saved)
        }
        let changed = try live.replacing(effects: [.trace(ink)])
        #expect(try changed.vectorImage() != vector)
        let toned = try live.replacing(effects: [.trace(ink), .invert])
        #expect(try toned.vectorImage() == nil)
        #expect(try toned.render().pixels == [255, 255, 255, 0, 0, 0, 0, 0, 0])
        #expect(try toned.flatten().source.embedded)
    }

    @Test func frozenDrawingOpensAsWrittenWithoutTracingItsInput() throws {
        let source = ImageInput.gradient(width: 9, height: 8, first: 0, last: 0xFFFFFF)
        let live = ImageRecipe(source: source, effects: [.trace(ink)])
        let frozen = try live.freeze()
        let bitmap = try live.renderInput()
        let swift = try MediaDocument.image(frozen).swiftSource()
        // Monochrome trace never generates a blue fill.
        let edited = swift.replacingOccurrences(of: "fill: 0x000000", with: "fill: 0x1632DA")
        #expect(edited != swift)
        TraceSettings.clearTraceCache()
        let first = try MediaDocument(swiftSource: edited)
        let again = try MediaDocument(swiftSource: first.swiftSource())
        guard case .image(let saved) = again else { Issue.record("Expected image"); return }
        let vector = try #require(try saved.vectorImage())
        #expect(vector.paths.contains { $0.fill == 0x1632DA })
        #expect(try saved.render() == vector.render())
        #expect(try saved.render() != frozen.render())
        #expect(saved.unfreeze() == live)
        // Palette construction is skipped on a cache hit.
        var events = [Double]()
        _ = try ink.trace(bitmap) { events.append($0) }
        #expect(events.contains { $0 > 0 && $0 < 1 })
        #expect(try saved.unfreeze().render() == frozen.render())
    }

    @Test func traceThenInvertKeepsItsOwnValidatedPixels() throws {
        let effects: [ImageEffect] = [.trace(ink), .invert]
        let other = try patch.render()
        let recipe = ImageRecipe(source: .vector(patch), effects: effects, frozen: .storing(other))
        let code = try MediaDocument.image(recipe).swiftSource()
        #expect(try MediaDocument(swiftSource: code) == .image(recipe))
        #expect(try recipe.render() == other)
        let bad = ImageRecipe(source: .vector(patch), effects: effects, frozen: .rgb(width: 2, height: 2, base64: ""))
        #expect(throws: MediaFailure.invalidImage) { try MediaDocument.image(bad).swiftSource() }
    }

    @Test func flattenedControlPointsAndColorsSurviveSwiftEdits() throws {
        let original = MediaDocument.image(ImageRecipe(source: .vector(patch)))
        let source = try original.swiftSource()
        #expect(source.contains(".quad(7, 1, 6, 5)"))
        let edit = source.replacingOccurrences(of: "0x1632DA", with: "0xB02F04")
            .replacingOccurrences(of: ".quad(7, 1,", with: ".quad(7, 0.5,")
        let doc = try MediaDocument(swiftSource: edit)
        #expect(try doc.swiftSource() == edit)
        guard case .image(let recipe) = doc else { Issue.record("Expected an image"); return }
        #expect(try recipe.vectorImage()?.paths.first?.fill == 0xB02F04)
        #expect(try recipe.render() != patch.render())
        let factory = try patch.swiftFactory(named: "Logo2")
        #expect(factory.hasPrefix("import ShakerMedia\n"))
        #expect(factory.contains("public func makeLogo2() -> VectorImage"))
        #expect(!factory.contains("ShakerEditor"))
        #expect(throws: TraceFailure.name) { try patch.swiftFactory(named: "Badge()") }
        for bad in [".move(nan,", ".move(edit(),", ".move(10,", ".move(1e999,"] {
            #expect(throws: (any Error).self) {
                try MediaDocument(swiftSource: source.replacingOccurrences(of: ".move(1,", with: bad))
            }
        }
        #expect(throws: MediaFailure.invalidSource) {
            try MediaDocument(swiftSource: source.replacingOccurrences(of: "0x1632DA", with: "0x-00000"))
        }
    }

    @Test func fabricationCoordinatesAreMillimetersAndClosedWithNoRepeatedEnd() throws {
        let input = try RGBImage(width: 4, height: 2, pixels: Array(repeating: 0, count: 24))
        let image = try ink.trace(input)
        let contours = try image.contours(millimetersPerPixel: 0.5)
        #expect(contours.count == 1)
        #expect(contours[0].count == 4)
        #expect(Set(contours[0]) == Set<SIMD2<Float>>([[0, 0], [2, 0], [2, 1], [0, 1]]))
        let dxf = String(decoding: try image.dxf(millimetersPerPixel: 0.5), as: UTF8.self)
        #expect(dxf.contains("$INSUNITS\n70\n4\n"))
        #expect(dxf.contains("LWPOLYLINE"))
        #expect(dxf.contains("90\n4\n70\n1\n"))
        #expect(dxf.hasSuffix("0\nEOF\n"))
        #expect(throws: TraceFailure.scale) { try image.dxf(millimetersPerPixel: -.infinity) }
    }

    @Test func malformedSettingsAndGeometryHaveExplicitBounds() throws {
        let tiny = try RGBImage(width: 1, height: 1, pixels: [0, 0, 0])
        for bad in [TraceSettings(colors: 0), .init(colors: 17), .init(threshold: .infinity),
                    .init(smoothing: .nan), .init(minimumArea: -1)] {
            #expect(throws: TraceFailure.settings) { try bad.trace(tiny) }
        }
        var invalid = patch
        invalid.paths[0].commands.removeLast()
        #expect(throws: TraceFailure.vector) { try invalid.svg() }
        invalid = patch
        invalid.paths[0].commands[1] = .line(.nan, 3)
        #expect(throws: TraceFailure.vector) { try invalid.render() }
        invalid = patch
        invalid.paths[0].fill = 0xFFFFFFFF
        #expect(throws: TraceFailure.vector) { try invalid.swiftFactory(named: "Art") }
        invalid.paths[0].commands = Array(repeating: .move(4, 4), count: VectorImage.commandLimit + 1)
        #expect(throws: TraceFailure.detail) { try invalid.render() }
        var pixels = [UInt8]()
        for i in 0..<10_000 {
            let value: UInt8 = (i / 100 + i % 100).isMultiple(of: 2) ? 0 : 255
            pixels += [value, value, value]
        }
        let dots = try RGBImage(width: 100, height: 100, pixels: pixels)
        #expect(throws: TraceFailure.detail) { try ink.trace(dots) }
    }
}
