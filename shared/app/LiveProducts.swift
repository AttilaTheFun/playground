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
        products.first { candidate in
            (product == candidate.product || (product.isEmpty && path == candidate.source))
                && ProjectProgram.example(in: folder, product: candidate.product) != nil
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
    let stop: (() -> Void)?

    var body: some View {
        let status = live.status(selected: selectedRevision, automatic: automatic)
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                #if os(macOS)
                if stop == nil, status.action != .openSource {
                    Text(verbatim: product.fileName).fontWeight(.medium)
                }
                #endif
                Text(verbatim: status.state.rawValue)
                ForEach(Array(product.names.indices), id: \.self) { i in
                    if live.samples.indices.contains(i) {
                        Text(verbatim: product.names[i] + " " + String(live.samples[i]))
                    }
                }
                Spacer()
                if status.action == .openSource {
                    Button(product.fileName, action: edit)
                } else if status.action == .apply {
                    Button("Apply", action: apply).disabled(live.compiling)
                }
                if let stop {
                    Button("Stop", action: stop)
                        .accessibilityIdentifier("stop-live-preview")
                }
            }
            if !live.diagnostic.isEmpty {
                Text(verbatim: live.diagnostic).foregroundStyle(.secondary)
                    .lineLimit(3)
            } else if status.action == .apply, status.state != .live && status.state != .compiling {
                Text("Choose Apply to run changes to this draft.")
            }
        }.font(.footnote)
    }
}
#endif
