import Foundation
import Glibc
import ShakerMedia
import Testing

@Test @MainActor func deckCommitPublishesOneCompleteEditOrKeepsTheNewerDeck() async throws {
    let png = try #require(Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAFklEQVR42mM8reDDwMDAxMDAwMDAAAAPPQE74DX0iAAAAABJRU5ErkJggg=="))
    let image = SlideElement(kind: .image, x: 20, y: 10, width: 100, height: 50, image: png)
    let slide = Slide(elements: Array(repeating: image, count: Deck.elementLimit))
    let full = Deck(slides: Array(repeating: slide, count: Deck.totalElementLimit / Deck.elementLimit))
    let original = Deck.starter
    var writes = [Deck]()
    let edits = DeckCommit()
    edits.enqueue(.replaceSlides(full))
    try await edits.drain(from: original, at: .init(), revision: nil, host: nil,
                          current: { original }, write: { writes.append($0) }, didCommit: { position in
        #expect(position == Deck.Selection())
    })
    #expect(writes == [full])

    // Simulate an agent edit between the initial read and publication.
    var current = original
    edits.enqueue(.replaceSlides(full))
    do {
        try await edits.drain(from: original, at: .init(), revision: nil, host: nil, current: {
            defer { current.slides[0].notes = "An agent's newer text" }
            return current
        }, write: { writes.append($0) }, didCommit: { _ in Issue.record("Selected a stale result") })
        Issue.record("A stale deck was accepted")
    } catch DeckCommit.Failure.changed {}
    #expect(writes.count == 1)
}

@Test @MainActor func deckCommitsUseEachPublishedRevisionInOrder() async throws {
    var current = Deck()
    var history = [Deck]()
    let edits = DeckCommit()
    let host = DeckCommit.Host(revision: { String(history.count) }, publish: { deck in
        history.append(current)
        current = deck
        return .init(revision: String(history.count), deck: deck)
    })
    edits.enqueue(.duplicateSlide)
    edits.enqueue(.notes("Second slide"))
    try await edits.drain(from: current, at: .init(), revision: "0", host: host, current: { current },
                          write: { _ in Issue.record("Bypassed the host") }, didCommit: { _ in })
    #expect(history.map { $0.slides.count } == [1, 2])
    #expect(history.last?.slides.last?.notes == "")
    #expect(current.slides.map(\.notes) == ["", "Second slide"])

    // Undo can restore exactly the same values at a different revision.
    edits.enqueue(.notes("Out of date"))
    do {
        try await edits.drain(from: current, at: .init(), revision: "1", host: host, current: { current },
                              write: { _ in Issue.record("Bypassed the host") }, didCommit: { _ in })
        Issue.record("The wrong revision was accepted")
    } catch DeckCommit.Failure.changed {}
    #expect(history.count == 2)
}

@Test @MainActor func deckFormattingKeepsBothQuickChangesOnTheSameObject() async throws {
    let item = SlideElement(kind: .text, x: 0, y: 0, width: 220, height: 50, text: "Title")
    let original = Deck(slides: [Slide(elements: [item])])
    let target = Deck.Selection(slide: 0, element: 0)
    var current = original
    var history = [SlideElement]()
    let edits = DeckCommit()
    edits.format({ $0.styleText(.bold(true)) }, in: original, at: target)
    edits.format({ $0.styleText(.italic(true)) }, in: original, at: target)
    try await edits.drain(from: current, at: target, revision: nil, host: nil, current: { current }, write: {
        current = $0
        history.append(current.slides[0].elements[0])
    }, didCommit: { _ in })
    #expect(history.map(\.bold) == [true, true])
    #expect(history.map(\.italic) == [false, true])

    // A newer slide must not inherit clicks intended for a different one.
    edits.enqueue(.duplicateSlide)
    edits.format({ $0.styleText(.underline(true)) }, in: current, at: target)
    do {
        try await edits.drain(from: current, at: target, revision: nil, host: nil, current: { current },
                              write: { current = $0 }, didCommit: { _ in })
        Issue.record("Applied stale formatting across a slide change")
    } catch DeckCommit.Failure.changed {}
    #expect(current.slides.count == 2)
    #expect(current.slides.allSatisfy { !$0.elements[0].underline })
}

@Test @MainActor func closingDeckWaitsForAcceptedEdits() async {
    let input = PendingEditorInput()
    let edits = DeckCommit()
    var deck = Deck.starter
    var writes = 0
    edits.enqueue(.duplicateSlide)
    edits.enqueue(.notes("Last edit"))
    let job = input.submit {
        do {
            try await edits.drain(from: deck, at: .init(), revision: nil, host: nil, current: { deck },
                                  write: { deck = $0; writes += 1 },
                                  didCommit: { _ in
                #expect(input.pending && !input.canLeave())
            })
        } catch { Issue.record("Could not finish queued edits: \(error)") }
    }
    // The first close can run before the worker even starts.
    #expect(input.committing && !input.canLeave())
    await job.value
    #expect(writes == 2)
    #expect(deck.slides[1].notes == "Last edit")
    #expect(!input.pending && input.canLeave())
}

@Test @MainActor func neverRebaseAQueuedFormatOntoAnAgentEdit() async throws {
    let edits = DeckCommit()
    var deck = Deck(slides: [Slide(elements: [
        SlideElement(kind: .text, x: 12, y: 8, width: 100, height: 36, text: "Title")
    ])])
    var revision = "before"
    var writes = 0
    let host = DeckCommit.Host(revision: { revision }, publish: { result in
        writes += 1
        deck = result
        revision = "published"
        let receipt = DeckCommit.Publication(revision: revision, deck: result)
        // Another main-actor action lands before the caller resumes.
        deck.slides[0].notes = "Agent"
        revision = "newer"
        return receipt
    })
    let target = Deck.Selection(slide: 0, element: 0)
    edits.format({ $0.styleText(.bold(true)) }, in: deck, at: target)
    edits.format({ $0.styleText(.italic(true)) }, in: deck, at: target)
    do {
        try await edits.drain(from: deck, at: target, revision: revision, host: host, current: { deck },
                              write: { _ in Issue.record("Bypassed the host") }, didCommit: { _ in })
        Issue.record("Applied an edit after the host was superseded")
    } catch DeckCommit.Failure.changed {}
    #expect(writes == 1)
    #expect(deck.slides[0].notes == "Agent")
    #expect(deck.slides[0].elements[0].bold)
    #expect(!deck.slides[0].elements[0].italic)
}

private func deckFolder() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
    return url
}

@Test func deckImportKeepsOneBoundedCopy() throws {
    let folder = try deckFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let picture = folder.appendingPathComponent("Café 🛶.png")
    let bytes = Data(repeating: 123, count: 4 * 1024 * 1024)
    try bytes.write(to: picture)
    let selected = try NativeOfficeFiles.read(NativeOfficeFiles.localURL(picture.path), format: .image)
    try (bytes + Data([0])).write(to: picture)
    #expect(selected == bytes)
    #expect(throws: OfficeFileIssue.size(.image)) { try NativeOfficeFiles.read(picture, format: .image) }
    #expect(throws: OfficeFileIssue.size(.image)) { try OfficeFileIssue.checkSize(0, format: .image) }

    let slides = folder.appendingPathComponent("Slides.pptx")
    try Data().write(to: slides)
    #expect(throws: OfficeFileIssue.size(.pptx)) { try NativeOfficeFiles.read(slides, format: .pptx) }
    let handle = try FileHandle(forWritingTo: slides)
    defer { try? handle.close() }
    let limit = 32 * 1024 * 1024
    try OfficeFileIssue.checkSize(limit, format: .pptx)
    try handle.truncate(atOffset: UInt64(limit + 1))
    #expect(throws: OfficeFileIssue.size(.pptx)) { try NativeOfficeFiles.read(slides, format: .pptx) }
}

@Test func deckImportRequiresRegularFilesAtFullPaths() throws {
    let folder = try deckFolder()
    let files = FileManager.default
    defer { try? files.removeItem(at: folder) }
    let file = folder.appendingPathComponent("Slides.pptx")
    let link = folder.appendingPathComponent("Link.pptx")
    let pipe = folder.appendingPathComponent("Pipe.pptx")
    try Data([1]).write(to: file)
    try files.createSymbolicLink(at: link, withDestinationURL: file)
    try #require(mkfifo(pipe.path, 0o600) == 0)
    for path in ["", "Slides.pptx", file.path + "\0.pptx"] {
        #expect(throws: OfficeFileIssue.path) { try NativeOfficeFiles.localURL(path) }
    }
    for invalid in [folder, link, pipe] {
        #expect(throws: OfficeFileIssue.unreadable) { try NativeOfficeFiles.read(invalid, format: .pptx) }
    }
}

@Test func deckExportsNeverOverwriteOrFollowExistingFiles() throws {
    let folder = try deckFolder()
    let files = FileManager.default
    defer { try? files.removeItem(at: folder) }
    let original = try NativeOfficeFiles.save(Data([1]), filename: "Review.pptx", in: folder)
    let link = folder.appendingPathComponent("Review 2.pptx")
    try files.createSymbolicLink(at: link, withDestinationURL: original)
    let copy = try NativeOfficeFiles.save(Data([2]), filename: "Review.pptx", in: folder)
    #expect(copy.lastPathComponent == "Review 3.pptx")
    #expect(try Data(contentsOf: original) == Data([1]))
    #expect(try Data(contentsOf: copy) == Data([2]))
    #expect(try files.destinationOfSymbolicLink(atPath: link.path) == original.path)
    for name in ["../outside.pptx", "folder/deck.pptx", "C:\\slides.pdf", ".hidden.pdf", "deck\0.pdf", "run.swift"] {
        #expect(throws: OfficeFileIssue.filename) { try NativeOfficeFiles.save(Data([3]), filename: name, in: folder) }
    }
}

@Test func canceledDeckExportWritesNothing() async throws {
    let folder = try deckFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let operation = Task.detached {
        withUnsafeCurrentTask { $0?.cancel() }
        return try NativeOfficeFiles.save(Data([1]), filename: "Canceled.pdf", in: folder)
    }
    await #expect(throws: CancellationError.self) { try await operation.value }
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
}
