#if os(macOS)
    import Foundation
    import WebKit

    /// Installed only by the combined application. Standalone Studio has
    /// neither a bundled compiler nor a scene SDK.
    @MainActor
    public enum StudioSceneCompiler {
        public static var compile: (@Sendable (String) async throws -> Data)?
    }

    private struct MacSceneError: Error, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }

    /// Each window owns its own ephemeral execution context. Only a user
    /// build can introduce new code. Inputs may use an accepted generation.
    @MainActor
    final class MacScene: NSObject, WKNavigationDelegate {
        private var page: WKWebView?
        private var enabled: [String] = []

        func ready(_ source: String) -> Bool { enabled.contains(source) }

        func accept(_ source: String) {
            page?.evaluateJavaScript("globalThis.sceneHost?.accept()")
            enabled.removeAll { $0 == source }
            enabled.append(source)
            if enabled.count > 2 { enabled.removeFirst() }
        }

        func cancel() {
            page?.evaluateJavaScript("globalThis.sceneHost?.cancel()")
        }

        func clear() {
            cancel()
            enabled.removeAll()
            page?.navigationDelegate = nil
            page = nil
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            if page === webView { clear() }
        }

        private func run(_ script: String, arguments: [String: String], in view: WKWebView) async throws -> String
        {
            try await withCheckedThrowingContinuation { continuation in
                view.callAsyncJavaScript(script, arguments: arguments, in: nil, in: .page) { result in
                    switch result {
                    case .success(let value):
                        if let text = value as? String {
                            continuation.resume(returning: text)
                        } else {
                            continuation.resume(throwing: MacSceneError("Missing scene response"))
                        }
                    case .failure(let error): continuation.resume(throwing: error)
                    }
                }
            }
        }

        private func context() async throws -> WKWebView {
            if let page { return page }
            let configuration = WKWebViewConfiguration()
            configuration.websiteDataStore = .nonPersistent()
            let view = WKWebView(frame: .zero, configuration: configuration)
            view.navigationDelegate = self
            view.loadHTMLString("<!doctype html><meta charset=utf-8>", baseURL: nil)
            let deadline = ContinuousClock.now + .seconds(5)
            while view.isLoading {
                guard ContinuousClock.now < deadline else { throw MacSceneError("Scene runtime did not load") }
                try await Task.sleep(nanoseconds: 10_000_000)
            }
            func script(_ name: String) throws -> String {
                guard let url = Bundle.main.url(forResource: name, withExtension: "js") else {
                    throw MacSceneError("Missing runtime resource " + name)
                }
                return try String(contentsOf: url, encoding: .utf8)
            }
            _ = try await run(
                try script("MacScene") + "\nsceneHost.install(driver, builder); return 'ready'",
                arguments: ["driver": try script("toolchain_driver"), "builder": try script("scene_builder")],
                in: view)
            try Task.checkCancellation()
            page = view
            return view
        }

        func evaluate(_ source: String, values: String, reuse: Bool) async throws -> String {
            guard let compile = StudioSceneCompiler.compile else { throw MacSceneError("No compiler available") }
            var bytes = ""
            if !ready(source) {
                guard !reuse else { throw MacSceneError("Build this source to enable inputs") }
                let data = try await compile(source)
                try Task.checkCancellation()
                bytes = data.base64EncodedString()
            }
            try Task.checkCancellation()
            let view = try await context()
            try Task.checkCancellation()
            let response = try await run(
                "return await sceneHost.evaluate(source, bytes, values)",
                arguments: ["source": source, "bytes": bytes, "values": values], in: view)
            try Task.checkCancellation()
            guard page === view else { throw MacSceneError("Scene runtime was replaced") }
            if response.hasPrefix("!Scene cache unavailable") {
                enabled.removeAll { $0 == source }
            }
            return response
        }
    }
#endif
