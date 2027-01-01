import Foundation
import ShakerEditor
import ShakerEditorDescription
import ShakerMedia

/// Apply registered tools to a media document without running Swift source.
/// A live operation persists the settings in the effect list. Committing
/// the result keeps only an editable vector drawing or oscillator bank.
public enum ToolActions {
    public enum Mode: String, CaseIterable, Sendable {
        case live, freeze, unfreeze, flatten
    }

    public static func fields(for tool: ToolRegistration) throws -> [ToolSetting] {
        switch tool {
        case .liveTrace: try LiveTrace.toolSettings()
        case .reconstructSound: try ReconstructSound.toolSettings()
        default: throw ToolSetting.Failure.unknownField
        }
    }

    public static func editing(_ document: MediaDocument, mode: Mode, tool: ToolRegistration? = nil,
                               settings: [String: String] = [:], index: Int? = nil) throws -> MediaDocument {
        try Task.checkCancellation()
        guard tool != nil || (index == nil && settings.isEmpty && mode != .live) else {
            throw MediaFailure.invalidEffect
        }
        switch document {
        case .image(var recipe):
            if let tool {
                guard tool == .liveTrace, mode != .unfreeze else { throw MediaFailure.invalidEffect }
                let position = index ?? recipe.effects.count
                var trace = LiveTrace()
                if recipe.effects.indices.contains(position), case .trace(let old) = recipe.effects[position] {
                    trace.settings = old
                }
                let edit = try trace.configured(with: settings)
                recipe = try recipe.tracing(edit.settings, at: position)
            }
            return .image(try applying(mode, to: recipe))
        case .audio(var recipe):
            if let tool {
                guard tool == .reconstructSound, mode != .unfreeze else { throw MediaFailure.invalidEffect }
                let position = index ?? recipe.effects.count
                var analyze = ReconstructSound()
                if recipe.effects.indices.contains(position), case .reconstruct(let detail) = recipe.effects[position] {
                    analyze.detail = detail
                }
                let edit = try analyze.configured(with: settings)
                recipe = try recipe.reconstructing(edit.detail, at: position)
            }
            return .audio(try applying(mode, to: recipe))
        default:
            throw MediaFailure.invalidSource
        }
    }

    private static func applying<I: MediaInput>(_ mode: Mode, to recipe: MediaRecipe<I>) throws -> MediaRecipe<I> {
        switch mode {
        case .live: recipe
        case .freeze: try recipe.freeze()
        case .unfreeze: recipe.unfreeze()
        case .flatten: try recipe.flatten()
        }
    }

    public struct Output: Sendable {
        public let bytes: Data
        public let match: ReconstructionScore?
        public init(bytes: Data, match: ReconstructionScore? = nil) {
            self.bytes = bytes
            self.match = match
        }
    }

    /// Swift output is an independently editable #Editor declaration.
    public static func run(_ tool: ToolRegistration, input: Data, settings: [String: String],
                           format: String) async throws -> Output {
        switch tool {
        case .liveTrace:
            guard ["swift", "svg", "bmp", "dxf"].contains(format) else { throw MediaFailure.invalidEffect }
            let trace = try LiveTrace().configured(with: settings)
            let vector = try await trace.process(input: RGBImage(bmp: input))
            try Task.checkCancellation()
            switch format {
            case "svg": return try Output(bytes: Data(vector.svg().utf8))
            case "dxf": return try Output(bytes: vector.dxf(millimetersPerPixel: 1))
            case "bmp": return try Output(bytes: vector.render().bmp())
            default:
                let source = try MediaDocument.image(.init(source: .vector(vector))).swiftSource()
                return Output(bytes: Data(source.utf8))
            }
        case .reconstructSound:
            guard ["swift", "wav"].contains(format) else { throw MediaFailure.invalidEffect }
            let analyze = try ReconstructSound().configured(with: settings)
            let buffer = try PCMBuffer(wav: input)
            let model = try await analyze.process(input: buffer)
            let rendered = try model.render()
            try Task.checkCancellation()
            let score = try ReconstructionScore(original: buffer, reproduction: rendered)
            if format == "wav" { return Output(bytes: rendered.wav(), match: score) }
            let source = try MediaDocument.audio(.init(source: .synthesized(model))).swiftSource()
            return Output(bytes: Data(source.utf8), match: score)
        default: throw MediaFailure.invalidEffect
        }
    }
}
