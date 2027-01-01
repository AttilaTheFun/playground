import Foundation
import ShakerMedia

/// The worker receives one in-memory asset or a self-contained media
/// recipe. It never receives a file handle or package path.
enum AudioJob: Codable {
    case analyze(wav: Data, detail: String)
    case render(source: String)
    case trace(bmp: Data, settings: TraceSettings)
    case renderImage(source: String)

    var preview: Bool {
        switch self {
        case .render, .renderImage: true
        case .analyze, .trace: false
        }
    }

    enum Reply: Codable {
        case analyzed(source: String, wav: Data, comparison: SpectralComparison)
        case rendered(wav: Data)
        case traced(VectorImage)
        case image(bmp: Data, drawing: VectorImage?)
        case failed(String)
    }
}
