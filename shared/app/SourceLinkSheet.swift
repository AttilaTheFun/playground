#if canImport(ShakerSourceLinks)
import Foundation
import Isomer
import ShakerSourceLinks
import SwiftUI
#if canImport(Orbit) && (os(iOS) || os(macOS))
import Orbit
#endif
#if os(iOS) || os(macOS)
import UniformTypeIdentifiers

private struct SwiftExport: FileDocument {
    static var readableContentTypes: [UTType] { [.swiftSource] }
    let data: Data

    init(_ copy: SwiftFileCopy) { data = copy.data }

    init(configuration: ReadConfiguration) throws {
        guard let bytes = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        data = bytes
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
#endif

/// Review the saved file before producing a portable copy. No account,
/// network request, project thumbnail, chat or runtime state is involved.
struct SourceLinkSheet: View {
    // Only the native process can set this. No project or agent input is used.
    static let player = SourcePlayer.native(override: ProcessInfo.processInfo.environment["SHAKER_PLAYER_URL"])
    let projectName: String
    let fileName: String
    #if canImport(Orbit) && (os(iOS) || os(macOS))
    private var readOrbit: (@MainActor () async throws -> OrbitDocument.Review)?
    @State private var orbit: OrbitDocument.Review?
    #endif
    @State private var checking = false
    let readSaved: () -> Data?
    @Environment(\.dismiss) private var dismiss
    @State private var review: SourceReview?
    @State private var link: URL?
    @State private var message = ""
    @State private var file: SwiftFileCopy?
    #if os(iOS) || os(macOS)
    @State private var exporting = false
    #else
    @State private var folder = ""
    @State private var pageIndex = 0
    #endif

    init(projectName: String, fileName: String, readSaved: @escaping () -> Data?) {
        self.projectName = projectName
        self.fileName = fileName
        self.readSaved = readSaved
    }

    #if canImport(Orbit) && (os(iOS) || os(macOS))
    init(readOrbit: @escaping @MainActor () async throws -> OrbitDocument.Review) {
        self.init(projectName: "Orbit", fileName: "Gravity.swift", readSaved: { nil })
        self.readOrbit = readOrbit
    }
    #endif

    var body: some View {
        NavigationStack {
            List {
                if let link {
                    Section("Link Created") {
                        Text("Anyone with this link can read the saved Swift and remix it. Later edits leave this copy unchanged.")
                        Text("\(link.absoluteString.utf8.count) characters · Some apps shorten long links.")
                            .font(.footnote)
                        Text("If this link fails during a player update, reload it in the browser after the update finishes.")
                            .font(.footnote)
                        Button("Copy Link") {
                            Clipboard.string = link.absoluteString
                            message = "Copied link"
                        }.accessibilityIdentifier("copy-source-link")
                        #if os(iOS) || os(macOS)
                        ShareLink(item: link)
                        #endif
                        Link("Open in Browser", destination: link)
                    }
                } else if checking {
                    ProgressView("Checking saved Swift…")
                } else if let copy = review {
                    Section("Review Saved Swift") {
                        #if canImport(Orbit) && (os(iOS) || os(macOS))
                        if let orbit {
                            Text("Gravity.swift · \(copy.bytes.count) bytes · \(orbit.length) link characters")
                            Text("Anyone with the link can read this Swift and the opening settings. Check for private information. Creating the link works offline and uploads nothing.")
                            Text("No other files, progress or unsaved game settings are included.").font(.footnote)
                            Text(verbatim: "Game · " + copy.player.address)
                            Text("Opening Settings").font(.headline)
                            Text(verbatim: orbit.settings.isEmpty ? "Game defaults" : orbit.settings.joined(separator: "\n"))
                        } else {
                            fileSummary(copy)
                        }
                        #else
                        fileSummary(copy)
                        #endif
                    }
                    Section("Source") {
                        if copy.requiresEscaping {
                            Text("Invisible characters are escaped and each line is quoted.").font(.footnote)
                        }
                        #if os(Linux)
                        let page = SourcePage(copy.display, index: pageIndex)
                        SourcePageText(page: page).textSelection(.enabled)
                        if page.count > 1 { SourcePageControls(page: page, index: $pageIndex) }
                        let last = page.index + 1 == page.count
                        #else
                        Text(verbatim: copy.display)
                            .font(.system(.caption, design: .monospaced))
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                        let last = true
                        #endif
                        Button("Create Link") { create(copy) }
                            .disabled(!last)
                            .accessibilityIdentifier("create-source-link")
                    }
                } else if let file {
                    Section("Save a Swift File") {
                        Text("This project exceeds the 64 KiB link limit. Save the entire Swift file instead. No assets or chat are included.")
                        Text(file.filename + " · " + String(file.data.count) + " bytes")
                        #if os(iOS) || os(macOS)
                        Button("Save File…") {
                            if current(file) { exporting = true }
                        }
                        #else
                        TextField("Destination folder", text: $folder).plainTextEntry()
                        Button("Save File") {
                            guard current(file) else { return }
                            do {
                                let result = try file.write(in: URL(fileURLWithPath: folder, isDirectory: true))
                                message = "Saved " + result.lastPathComponent
                            } catch { message = error.localizedDescription }
                        }.disabled(!folder.hasPrefix("/"))
                        #endif
                    }
                } else {
                    Button("Review Again") { load() }
                }
                if !message.isEmpty { Text(message) }
            }
            #if os(Linux)
            // Start a new page at the top of its source review.
            .id(pageIndex)
            #endif
            .navigationTitle("Share Swift")
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
        }
        .windowSheetFrame(minWidth: 480, minHeight: 540)
        .onAppear { if link == nil && review == nil && file == nil { load() } }
        #if os(iOS) || os(macOS)
        .fileExporter(isPresented: $exporting, document: file.map(SwiftExport.init),
                      contentType: .swiftSource, defaultFilename: file?.filename) { result in
            do { message = "Saved " + (try result.get()).lastPathComponent }
            catch { message = error.localizedDescription }
        }
        #endif
    }

    @ViewBuilder private func fileSummary(_ copy: SourceReview) -> some View {
        Text(verbatim: "\(fileName) · \(copy.bytes.count) bytes · No assets, chat or other files")
        Text("Anyone with the link can read the entire Swift file. Check for private information before sharing. Creating a link works offline and uploads nothing.")
        if copy.player.address != SourcePlayer.publishedAddress {
            Text("Custom player. Only open this link if you trust the site with the entire file.")
                .font(.headline)
        }
        Text(verbatim: "Player · " + copy.player.address)
        Text("Test the link before sharing. The player supports a subset of SwiftUI and Shaker games.")
            .font(.footnote)
    }

    #if canImport(Orbit) && (os(iOS) || os(macOS))
    private func checkOrbit(_ read: @escaping @MainActor () async throws -> OrbitDocument.Review,
                            creating previous: OrbitDocument.Review? = nil) {
        guard !checking else { return }
        checking = true
        message = ""
        Task { @MainActor in
            defer { checking = false }
            do {
                let current = try await read()
                if let previous {
                    link = try previous.link(ifCurrent: current)
                    review = nil
                    orbit = nil
                } else {
                    guard let game = SourcePlayer(OrbitDocument.publishedAddress) else {
                        throw SourceReview.Failure.invalidDestination
                    }
                    review = try SourceReview(bytes: current.gravity, player: game)
                    orbit = current
                }
            } catch {
                review = nil
                orbit = nil
                message = error.localizedDescription + " To share other changes, send the Swift package as a ZIP."
            }
        }
    }
    #endif

    private func load() {
        #if canImport(Orbit) && (os(iOS) || os(macOS))
        if let readOrbit { checkOrbit(readOrbit); return }
        #endif
        message = ""
        #if os(Linux)
        pageIndex = 0
        #endif
        guard let data = readSaved() else {
            message = "Could not confirm the saved Swift file. Check for external edits and try again."
            return
        }
        if data.count > 65536 {
            file = SwiftFileCopy(data: data, projectName: projectName)
            return
        }
        guard let player = Self.player else {
            message = "The configured player address is invalid."
            return
        }
        review = try? SourceReview(bytes: data, player: player)
        if review == nil { message = "Save a nonempty UTF-8 Swift file up to 64 KiB without null characters." }
    }

    private func current(_ copy: SwiftFileCopy) -> Bool {
        guard copy.data == readSaved() else {
            file = nil
            message = "The saved file changed. Review it again before saving a copy."
            return false
        }
        return true
    }

    private func create(_ copy: SourceReview) {
        #if canImport(Orbit) && (os(iOS) || os(macOS))
        if let readOrbit { checkOrbit(readOrbit, creating: orbit); return }
        #endif
        do {
            link = try copy.link(ifCurrent: readSaved())
            review = nil
            message = ""
        } catch SourceReview.Failure.changed {
            review = nil
            message = "The saved file changed. Review it again to make a link."
        } catch {
            message = "Could not create a link for this project."
        }
    }
}
#endif
