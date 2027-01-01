import Foundation
import ShakerEditor
import SwiftUI

@MainActor private var endpoint: EditorEndpoint<GuestEditor>?

/// The host writes the snapshot into iso_hot_alloc scratch memory before start.
/// Both exported functions synchronously copy bytes. The host owns the memory.
@_cdecl("shaker_editor_load")
public func loadEditor(_ bytes: UnsafePointer<UInt8>, _ count: Int32) -> Int32 {
    guard (1...65_536).contains(count) else { return 0 }
    let snapshot = Data(bytes: bytes, count: Int(count))
    return MainActor.assumeIsolated {
        guard endpoint == nil else { return 0 }
        endpoint = try? EditorEndpoint(GuestEditor.self, snapshot: snapshot, initial: GuestEditor.Model())
        return endpoint == nil ? 0 : 1
    }
}

@_cdecl("shaker_editor_change")
public func takeChange(_ bytes: UnsafeMutablePointer<UInt8>, _ capacity: Int32) -> Int32 {
    guard let reply = MainActor.assumeIsolated({ endpoint?.reply }) else { return 0 }
    guard capacity >= reply.count else { return -1 }
    reply.copyBytes(to: bytes, count: reply.count)
    return Int32(reply.count)
}

@main private struct Guest: App {
    var body: some Scene {
        WindowGroup {
            if let endpoint { endpoint.editor }
        }
    }
}
