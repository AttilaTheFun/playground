#if PLAYGROUND_METAL_SHELL
import IsomerNativeRuntime
import IsomerWasmView
import PlaygroundServices
import SwiftUI

/// The linked feature has one process-wide render context. Keep its
/// callbacks alive when the Mac window closes. Project runs have their
/// own WasmViewModel and continue to choose their engine independently.
@MainActor @Observable
final class MetalShell {
    static let shared = MetalShell()

    let model = WasmViewModel(runtime: { _ in NativeFeatureRuntime() })
    var running = false
    var webURL: URL?
    var webTitle = ""

    private init() {
        ShellBridge.availabilityChanged = { canCreate, canRun in
            PlaygroundActions.shared.canMakeProjects = canCreate
            PlaygroundActions.shared.projectOpen = canRun
        }
        ShellBridge.presentRun = { [weak self] in self?.running = true }
        ShellBridge.presentWeb = { [weak self] url, title in
            self?.webTitle = title
            self?.webURL = url
        }
    }
}

struct MetalShellView: View {
    @State private var shell = MetalShell.shared

    var body: some View {
        WasmView(model: shell.model, provider: CompiledFeatureProvider(), renderer: .gpu)
            .runCover(isPresented: $shell.running)
            .sheet(isPresented: Binding(
                get: { shell.webURL != nil },
                set: { if !$0 { shell.webURL = nil } }
            )) {
                WebRunSheet(url: shell.webURL, title: shell.webTitle)
            }
    }
}
#endif
