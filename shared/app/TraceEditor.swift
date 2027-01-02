#if canImport(ShakerMedia) && canImport(ShakerEditor)
import Foundation
import ShakerEditor
@_spi(ShakerAnalysis) import ShakerMedia
import ShakerTools
import SwiftUI

/// A preview belongs to one exact recipe, including its resolved resources.
struct TraceResult: Sendable {
    let model: ImageRecipe
    let drawing: VectorImage

    @MainActor static func render(_ model: ImageRecipe) async throws -> (image: RGBImage, drawing: VectorImage?) {
        #if os(WASI)
        let input = model.isFrozen ? try model.flatten() : model
        if case .vector = input.source { return try await BrowserProjectHost.renderImage(input) }
        if input.effects.contains(where: { if case .trace = $0 { true } else { false } }) {
            return try await BrowserProjectHost.renderImage(input)
        }
        #endif
        return try await officeFileWork {
            let drawing = try model.vectorImage()
            return (try drawing?.render() ?? model.render(), drawing)
        }
    }
}
#endif
