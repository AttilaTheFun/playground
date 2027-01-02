import Foundation
import ShakerMedia

// A single bounded scalar, with no project or DOM handles in this worker.
@_extern(wasm, module: "shaker", name: "progress")
private func reportProgress(_ fraction: Double)

private func run(_ job: AudioJob) throws -> AudioJob.Reply {
    switch job {
    case .analyze(let wav, let name):
        guard let detail = SpectralSound.Detail(rawValue: name) else { throw MediaFailure.invalidSource }
        let review = try AudioReconstruction.analyze(PCMBuffer(wav: wav), detail: detail) {
            reportProgress($0)
        }
        let recipe = AudioRecipe(source: .synthesized(review.sound))
        return .analyzed(source: try MediaDocument.audio(recipe).swiftSource(),
                         wav: review.reproduction.wav(), comparison: review.comparison)
    case .render(let source):
        guard case .audio(let recipe) = try MediaDocument(swiftSource: source),
              recipe.resourcePaths.isEmpty, !recipe.isFrozen else { throw MediaFailure.invalidSource }
        return .rendered(wav: try recipe.render().wav())
    case .trace(let bytes, let settings):
        guard bytes.count <= MediaDocument.resourceByteLimit else { throw MediaFailure.limit }
        return .traced(try settings.trace(RGBImage(bmp: bytes)))
    case .renderImage(let source):
        guard case .image(let recipe) = try MediaDocument(swiftSource: source),
              recipe.resourcePaths.isEmpty else { throw MediaFailure.invalidSource }
        let drawing = try recipe.vectorImage()
        let bmp = try (drawing?.render() ?? recipe.render()).bmp()
        return .image(bmp: bmp, drawing: drawing)
    }
}

/// One invocation per worker. JavaScript owns the two buffers for the
/// lifetime of this instance and destroys the whole instance on Cancel.
@_cdecl("shaker_audio")
public func processAudio(_ input: UnsafePointer<UInt8>, _ count: Int32,
                         _ output: UnsafeMutablePointer<UInt8>, _ capacity: Int32) -> Int32 {
    guard (1...8_388_608).contains(count), (1...8_388_608).contains(capacity) else { return 0 }
    let reply: AudioJob.Reply
    do {
        let request = try JSONDecoder().decode(AudioJob.self, from: Data(bytes: input, count: Int(count)))
        reply = try run(request)
    } catch {
        reply = .failed(error.localizedDescription)
    }
    let encoder = JSONEncoder()
    encoder.outputFormatting = .withoutEscapingSlashes
    guard let data = try? encoder.encode(reply), data.count <= Int(capacity) else { return 0 }
    data.copyBytes(to: output, count: data.count)
    return Int32(data.count)
}
