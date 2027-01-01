/// A transformation advertised in Editor.swift. Discovery reads metadata only.
/// Its ordered pair of type names describes the call to process(input:).
public struct ToolRegistration: Hashable, Identifiable, Sendable {
    public let name: String
    public let product: String
    public let type: String
    public let input: String
    public let output: String
    public let symbol: String
    public var id: String { product + "." + type }

    public static func tool(_ name: String, product: String, type: String,
                            input: String, output: String, symbol: String = "wand.and.stars") -> Self {
        Self(name: name, product: product, type: type, input: input, output: output, symbol: symbol)
    }

    public static let liveTrace = tool("Live Trace", product: "Shaker", type: "LiveTrace",
                                       input: "RGBImage", output: "VectorImage", symbol: "scribble")
    public static let reconstructSound = tool("Reconstruct Sound", product: "Shaker", type: "ReconstructSound",
                                              input: "PCMBuffer", output: "SpectralSound", symbol: "waveform")

    static func defaults(for editors: [EditorRegistration]) -> [Self] {
        editors.compactMap { editor in
            switch editor {
            case .image: .liveTrace
            case .audio: .reconstructSound
            default: nil
            }
        }
    }
}

public extension EditorConfiguration {
    /// Preserve the order from Editor.swift, including when choosing the next
    /// tool in a chain. Only exact types match.
    func matchingTools(input: String) -> [ToolRegistration] {
        tools.filter { $0.input == input }
    }
}
