#if canImport(ShakerMCP) && (os(macOS) || os(Linux))
import Foundation
import ShakerWorkspace
import SwiftUI
#if os(macOS)
import Orbit
#endif

/// Trusted previews are linked into Shaker. The opened folder supplies
/// Swift text for one function, never a binary or a manifest to execute.
@MainActor struct LiveProduct {
    let product: String
    let source: String
    let function: LiveFunctionSpec
    let names: [String]
    let screen: @MainActor (LiveFunctionEditor) -> AnyView

    private static let products = [
        LiveProduct(
            product: "Orbit", source: "Orbit/Abilities/Gravity.swift",
            function: .init(name: "gravityV1", range: -12...12, samples: [[5, 9, 1, 0], [8, 4, 1, 1]]),
            names: ["Ground", "Air"]
        ) { editor in
            #if os(macOS)
            AnyView(OrbitScreen { speed, gravity, energy, airborne in
                editor.evaluate([speed, gravity, energy, airborne])
            })
            #else
            AnyView(EmptyView())
            #endif
        }
    ]

    static func match(_ folder: SwiftPackageFolder?, product: String, path: String) -> LiveProduct? {
        guard let folder, let summary = folder.summary, OrbitExample.usesBundledShaker(summary),
              !folder.hasDraft("Package.swift") else { return nil }
        return products.first {
            (product == $0.product || (product.isEmpty && path == $0.source))
                && summary.executableTargets[$0.product] != nil
                && folder.paths.contains($0.source)
                && summary.sourcePaths(for: $0.product, in: [$0.source]) == [$0.source]
        }
    }

    var fileName: String { String(source.split(separator: "/").last ?? "") }
}

struct LiveProductStatus: View {
    let product: LiveProduct
    let live: LiveFunctionEditor
    let selectedRevision: String?
    let automatic: Bool
    let edit: () -> Void
    let apply: () -> Void
    let stop: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                if live.compiling {
                    Text("Compiling…")
                } else if live.revision == nil {
                    Text("Built-in version")
                } else if !live.diagnostic.isEmpty || (selectedRevision != nil && live.revision != selectedRevision) {
                    Text("Previous version")
                } else {
                    Text("Live")
                }
                ForEach(Array(product.names.indices), id: \.self) { i in
                    if live.samples.indices.contains(i) {
                        Text(verbatim: product.names[i] + " " + String(live.samples[i]))
                    }
                }
                Spacer()
                if selectedRevision == nil {
                    Button(product.fileName, action: edit)
                } else if !automatic || !live.diagnostic.isEmpty {
                    Button("Apply", action: apply).disabled(live.compiling)
                }
                Button("Stop", action: stop)
                    .accessibilityIdentifier("stop-live-preview")
            }
            if !live.diagnostic.isEmpty {
                Text(verbatim: live.diagnostic).foregroundStyle(.secondary)
                    .lineLimit(3)
            } else if !automatic, selectedRevision != nil {
                Text("Choose Apply to run changes to this draft.")
            }
        }.font(.footnote)
    }
}
#endif
