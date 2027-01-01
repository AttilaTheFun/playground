import ShakerEditor
import ShakerMedia

/// Turn a sampled performance into independent oscillators and noise bands.
/// The returned Swift model has no references to the recording or window.
public nonisolated struct ReconstructSound: Tool, EditableModel, Sendable {
    public var detail: SpectralSound.Detail

    public init(detail: SpectralSound.Detail = .balanced) {
        self.detail = detail
    }

    private var level: Int {
        get {
            switch detail { case .compact: 0; case .balanced: 1; case .detailed: 2 }
        }
        set {
            switch newValue {
            case 0: detail = .compact
            case 1: detail = .balanced
            case 2: detail = .detailed
            default: break
            }
        }
    }

    public static var editableFields: [any EditableField<Self>] {
        [EditableProperty("level", keyPath: \Self.level, defaultValue: 1,
                          range: 0...2, label: "Detail (0 compact, 1 balanced, 2 detailed)")]
    }

    public func process(input: PCMBuffer) async throws -> SpectralSound {
        try Task.checkCancellation()
        ToolProgress.report(0)
        let sound = try SpectralSound.reconstructing(input, detail: detail)
        try Task.checkCancellation()
        ToolProgress.report(1)
        return sound
    }
}
