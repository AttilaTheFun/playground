import Foundation
import Isomer
#if canImport(ShakerMedia)
@_spi(Office) import ShakerMedia
#endif
import SwiftUI

/// Settings: a sheet from the sidebar's gear, or the Mac's Settings window
/// (⌘,), which has no Done.
public struct ShakerSettings: View {
    let hasProjects: Bool
    /// In the Mac's Settings window, not a sheet.
    let inWindow: Bool
    private let onDone: (() -> Void)?
    @Environment(\.dismiss) private var dismiss

    /// The Mac settings window uses the capabilities of the active host.
    public init() {
        self.init(hasProjects: ShakerHost.service?.supportsProjects() ?? false, inWindow: true)
    }

    @Binding private var nextRenderer: String?
    @AppStorage("dev.isomer.shaker.graphics.nextRenderer") private var savedShellRenderer = "component"
    @AppStorage("dev.isomer.shaker.graphics.projectRenderer") private var projectRenderer = "component"

    init(hasProjects: Bool, inWindow: Bool = false, nextRenderer: Binding<String?> = .constant(nil),
         onDone: (() -> Void)? = nil) {
        self.onDone = onDone
        _nextRenderer = nextRenderer
        self.hasProjects = hasProjects
        self.inWindow = inWindow
    }

    // A linked shell and the Settings window share the same preferences
    // domain. Browser and Android choices go through the host command.
    private var rendererChoice: (component: String, active: String, next: Binding<String>)? {
        if let host = ShakerHost.service, host.supports("shell-renderer") {
            let active = host.supports("shell-metal") ? "MetalRenderer" : "SwiftUI"
            return ("SwiftUI", active, $savedShellRenderer)
        }
        let environment = ProcessInfo.processInfo.environment
        guard let component = environment["ISOMER_COMPONENT_RENDERER"],
              let active = environment["ISOMER_RENDERER_ACTIVE"] else { return nil }
        let saved = environment["ISOMER_RENDERER_NEXT"] == "MetalRenderer" ? "metal" : "component"
        return (component, active, Binding(
            get: { nextRenderer ?? saved },
            set: { nextRenderer = $0 }
        ))
    }

    /// What runs a build in the app (a host with the "engines" capability:
    /// the iPhone's AppleRun.Engine reads it).
    @AppStorage("shaker.engine") private var engine = "wasmKit"
    /// Whether a run shows its engine's timings over it (a host with the
    /// "timings" capability). Off by default.
    @AppStorage("shaker.showTimings") private var showTimings = false

    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var columns: NavigationSplitViewVisibility = .all
    @State private var compactColumn: NavigationSplitViewColumn = .sidebar
    @State private var selection: String?

    private var pane: Binding<String?> {
        #if os(macOS)
        if inWindow {
            let actions = ShakerActions.shared
            return Binding(get: { actions.settingsPane }, set: { actions.settingsPane = $0 })
        }
        #endif
        return $selection
    }

    public var body: some View {
        NavigationSplitView(columnVisibility: $columns, preferredCompactColumn: $compactColumn) {
            List(selection: pane) {
                Label("General", systemImage: "gearshape")
                    .tag("general").accessibilityIdentifier("settings-general")
                Label("MCP Setup", systemImage: "terminal")
                    .tag("mcp").accessibilityIdentifier("settings-mcp")
                if rendererChoice != nil || ShakerHost.service?.supports("project-renderer") == true {
                    Label("Rendering", systemImage: "display")
                        .tag("rendering").accessibilityIdentifier("settings-rendering")
                }
            }
            .navigationTitle("Settings")
            .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 280)
            #if (os(iOS) || os(macOS)) && !ISOMER_SWIFTUI
            .toolbar(removing: .sidebarToggle)
            #endif
            .toolbar {
                if !inWindow {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") {
                            if let onDone { onDone() } else { dismiss() }
                        }.accessibilityIdentifier("settings-done")
                    }
                }
            }
        } detail: {
            let selected = pane.wrappedValue ?? "general"
            Form {
                if selected == "mcp" {
                    agentSetup
                } else if selected == "rendering" {
                    rendering
                } else {
                    general
                }
            }
            #if (os(iOS) || os(macOS)) && !ISOMER_SWIFTUI
            .formStyle(.grouped)
            #endif
            .navigationTitle(selected == "mcp" ? "MCP Setup" : selected == "rendering" ? "Rendering" : "General")
            .id(selected)
        }
        .navigationSplitViewStyle(.balanced)
        .onAppear {
            if sizeClass != .compact && pane.wrappedValue == nil { pane.wrappedValue = "general" }
        }
        .onChange(of: selection) { _, chosen in
            if sizeClass == .compact { compactColumn = chosen == nil ? .sidebar : .detail }
        }
    }

    @ViewBuilder private var agentSetup: some View {
        #if canImport(ShakerMCP) && (os(macOS) || os(Linux))
        if ShakerHost.service?.supports("shell-metal") == true {
            Section("Desktop editing") {
                Text("In Rendering, choose SwiftUI and reopen Shaker to use the desktop editor with MCP.")
            }
        } else {
            DesktopAgentSettings()
        }
        #else
        Section("Desktop editing") {
            Text("Open Shaker on Mac or Linux and choose Settings → MCP Setup to connect a local agent.")
            Text("This app can edit and run Swift locally without an account.")
        }
        #endif
    }

    @ViewBuilder private var rendering: some View {
        if let choice = rendererChoice {
            Section {
                LabeledContent("Running with", value: choice.active)
                Picker("Next launch", selection: choice.next) {
                    Text(choice.component).tag("component")
                    Text("MetalRenderer").tag("metal")
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("shaker-renderer")
            } header: {
                Text("Shaker renderer")
            } footer: {
                Text("Reload the page or quit and reopen Shaker to apply your choice.")
            }
        }
        if ShakerHost.service?.supports("project-renderer") == true {
            Section {
                Picker("Project renderer", selection: $projectRenderer) {
                    Text(ShakerHost.service?.supports("web-project") == true ? "DOM" : "SwiftUI")
                        .tag("component")
                    Text("MetalRenderer").tag("metal")
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("project-renderer")
            } header: {
                Text("Project renderer")
            } footer: {
                if ShakerHost.service?.supports("web-project-dom-only") == true {
                    Text("WebGPU is unavailable in this browser. Projects will run with DOM.")
                } else {
                    Text("Applies the next time you run a project. This choice is independent of the Shaker renderer.")
                }
            }
        }
    }

    @ViewBuilder private var general: some View {
        if hasProjects, ShakerHost.service?.supports("engines") == true
            || ShakerHost.service?.supports("timings") == true {
            Section {
                if ShakerHost.service?.supports("engines") == true {
                    Picker("Engine", selection: $engine) {
                        Text("WasmKit (interpreter)").tag("wasmKit")
                        Text("Web view (JIT)").tag("webView")
                    }
                    .accessibilityIdentifier("run-engine")
                }
                if ShakerHost.service?.supports("timings") == true {
                    Toggle("Show timings", isOn: $showTimings)
                        .accessibilityIdentifier("show-timings")
                }
            } header: {
                Text("Run")
            } footer: {
                Text(ShakerHost.service?.supports("engines") == true
                    ? "The engine runs your code inside Shaker. Changes apply on the next run. Show timings reports how long the first frame takes and how quickly the app responds to input."
                    : "Show timings reports how long the first frame takes and how quickly the app responds to input.")
            }
        }
        if hasProjects {
            Section("Compiler") {
                Text(ShakerHost.service?.toolchainStatus() ?? "no host").font(.footnote)
            }
        }
        Section("About") {
            LabeledContent("Version", value: AppInfo.version)
            #if canImport(ShakerMedia)
            DisclosureGroup("Shaker Folio Font License") {
                Text(verbatim: OfficePDFTypeface.license)
                    .font(.footnote)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            .accessibilityIdentifier("settings-folio-license")
            #endif
        }
    }
}
