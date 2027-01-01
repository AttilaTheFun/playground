#if os(WASI) || os(Android)
import SwiftUI

extension View {
    /// A compiler download can be retried without leaving the project or
    /// changing source. Ordinary Swift errors retain the full diagnostics.
    func browserBuildError(_ message: Binding<String?>, retry: @escaping () -> Void) -> some View {
        let title = "The Swift compiler couldn’t load."
        let unavailable = { message.wrappedValue?.hasPrefix(title) == true }
        return alert(title, isPresented: Binding(
            get: { unavailable() },
            set: { if !$0 && unavailable() { message.wrappedValue = nil } }
        )) {
            Button("Retry") {
                message.wrappedValue = nil
                retry()
            }
            Button("Cancel", role: .cancel) { message.wrappedValue = nil }
        } message: {
            Text("Check your connection and try again. Your source is still here.")
        }
        .sheet(isPresented: Binding(
            get: { message.wrappedValue != nil && !unavailable() },
            set: { if !$0 && !unavailable() { message.wrappedValue = nil } }
        )) {
            BuildDiagnosticsSheet(diagnostics: message.wrappedValue ?? "")
        }
    }
}
#endif
