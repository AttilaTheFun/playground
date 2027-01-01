import Foundation
import IsomerFFI
import ShakerMedia

/// Document access belongs to the editor process. The generated guest
/// bridge receives neither this service nor any Android document URI.
@ExportedInterface(namespace: "shaker_web")
public protocol AndroidProjectService {
    func examplesZIP() -> String
    func chooseZIP() async throws -> String
    func chooseMedia(image: Bool) async throws -> String
    func chooseOffice(format: String) async throws -> String
    func playMedia(base64: String) async throws
    func stopMedia()
    func downloadMedia(image: Bool, base64: String)
    func downloadOffice(name: String, base64: String) async throws -> Bool
    func downloadZIP(name: String, base64: String)
    func downloadSource(name: String, text: String)
    func compilerSetup() async throws -> String
    func compilerStep(id: String, link: Bool, arguments: String) async throws -> String
    func publishApplication(id: String) async throws
}

@ExportedFunction(namespace: "shaker_web")
public func installAndroidProjects(host: any AndroidProjectService) {
    BrowserProjectHost.service = host
}

extension AndroidProjectService {
    private func build(_ sources: String, module: String? = nil, main: Int32? = nil) async throws -> AndroidCompiler.Product {
        let setup = try await compilerSetup()
        let configuration = try JSONDecoder().decode(AndroidCompiler.Configuration.self, from: Data(setup.utf8))
        return try await AndroidCompiler(configuration: configuration).build(
            sources, library: module, main: main,
            invoke: { id, link, args in
                let arguments = String(decoding: try JSONEncoder().encode(args), as: UTF8.self)
                return try await compilerStep(id: id, link: link, arguments: arguments)
            }, publish: { try await publishApplication(id: $0) })
    }

    func compileTarget(sources: String) async throws -> String {
        do {
            guard case .application = try await build(sources) else { throw BrowserProgram.Issue.changed }
            return ""
        } catch let error as CompileError { return error.diagnostics }
    }

    func compileLibrary(module: String, sources: String) async throws -> String {
        do {
            guard case .library(let result) = try await build(sources, module: module) else { throw BrowserProgram.Issue.changed }
            return String(decoding: try JSONEncoder().encode(result), as: UTF8.self)
        } catch let error as CompileError {
            return String(decoding: try JSONEncoder().encode(["diagnostics": error.diagnostics]), as: UTF8.self)
        }
    }

    func compileCommand(id: String, main: Int32, sources: String) async throws -> String {
        do {
            guard case .command(let wasm, let resources) = try await build(sources, main: main)
            else { throw BrowserProgram.Issue.changed }
            await AndroidCommand.shared.prepare(id: id, wasm: wasm, resources: resources)
            return ""
        } catch let error as CompileError { return error.diagnostics }
    }

    func interactiveCommands() -> Bool { true }

    @MainActor
    func startCommand(id: String, title: String, input: String) -> Bool {
        AndroidCommand.shared.start(id: id, title: title)
    }

    @MainActor
    func nextCommandEvent(id: String) async throws -> String { try await AndroidCommand.shared.next(id: id) }

    @MainActor
    func commandInput(id: String, line: String, eof: Bool) -> Bool {
        AndroidCommand.shared.input(id: id, line: line, eof: eof)
    }

    @MainActor
    func stopCommand(id: String) { AndroidCommand.shared.stop(id: id) }
}

extension BrowserSources {
    static var browser: BrowserSources { AndroidSources(root: ShakerFiles.root).sources }
}

/// The portable editor owns manifests, validation, product selection,
/// drafts and ZIP format. Android supplies storage and a document picker.
enum BrowserProjectHost {
    nonisolated(unsafe) static var service: (any AndroidProjectService)?

    @MainActor
    static func pickMedia(image: Bool) -> (@MainActor () async throws -> Data?)? {
        guard let picker = service else { return nil }
        return {
            let text = try await picker.chooseMedia(image: image)
            guard !text.isEmpty else { return nil }
            guard let data = Data(base64Encoded: text), data.count <= MediaDocument.resourceByteLimit
            else { throw MediaFailure.invalidSource }
            return data
        }
    }

    @MainActor
    static func pickOffice(format: OfficeFormat) -> (@MainActor () async throws -> Data?)? {
        guard let picker = service else { return nil }
        return {
            let text = try await picker.chooseOffice(format: format.rawValue)
            guard !text.isEmpty else { return nil }
            guard let data = Data(base64Encoded: text) else { throw OfficeFileIssue.unreadable }
            try OfficeFileIssue.checkSize(data.count, format: format)
            return data
        }
    }

    @MainActor
    static func collect(_ picker: any AndroidProjectService, archive: Bool) async throws -> (BrowserFolder, String)? {
        guard archive else { throw BrowserPackage.invalid }
        let result = try await picker.chooseZIP()
        guard !result.isEmpty else { return nil }
        guard let bytes = Data(base64Encoded: result) else { throw BrowserPackage.invalid }
        let package = try BrowserPackage(bytes)
        return (try await package.copy(in: ShakerFiles.root, sources: .browser), package.title)
    }

    @MainActor
    static func examples(reusing current: BrowserFolder?, restoring: Bool) async throws -> BrowserFolder? {
        try await AndroidSources(root: ShakerFiles.root).examples(reusing: current, restoring: restoring) {
            guard let encoded = service?.examplesZIP(), !encoded.isEmpty,
                  let zip = Data(base64Encoded: encoded) else { throw BrowserSelection.Failure.storage }
            return zip
        }
    }
}
