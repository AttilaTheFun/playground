import Foundation
import ShakerMedia

/// The worker receives only one in-memory sound or a self-contained
/// synthesized recipe. It never receives a file handle or package path.
enum AudioJob: Codable {
    case analyze(wav: Data, detail: String)
    case render(source: String)

    enum Reply: Codable {
        case analyzed(source: String, wav: Data, comparison: SpectralComparison)
        case rendered(wav: Data)
        case failed(String)
    }
}
