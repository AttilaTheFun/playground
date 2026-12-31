#if (os(macOS) || os(iOS)) && canImport(ShakerProjectLibrary)
import Foundation
import ShakerWorkspace
import SwiftUI

/// Let OutlineGroup manage ordinary folders. Disclose the ancestors of
/// the requested file without opening every folder in a large checkout.
struct PackageBranches<Row: View>: View {
    let items: [ProjectTreeItem]
    let revealed: String?
    let request: UUID?
    var searching = false
    @ViewBuilder let row: (ProjectTreeItem) -> Row

    var body: some View {
        ForEach(items) { item in
            if let children = item.children,
               searching || revealed?.hasPrefix(item.path + "/") == true {
                RevealedDirectory(request: request) {
                    PackageBranches(items: children, revealed: revealed, request: request,
                                    searching: searching, row: row)
                } label: {
                    row(item)
                }
            } else if item.children != nil {
                OutlineGroup(item, children: \.children) { node in row(node) }
            } else {
                row(item)
            }
        }
    }
}

private struct RevealedDirectory<Content: View, Label: View>: View {
    let request: UUID?
    @State private var expanded = true
    @ViewBuilder let content: () -> Content
    @ViewBuilder let label: () -> Label

    var body: some View {
        DisclosureGroup(isExpanded: $expanded, content: content, label: label)
            .onChange(of: request) { _, _ in expanded = true }
    }
}
#endif
