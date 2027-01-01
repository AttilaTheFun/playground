import Foundation
import ShakerEditorDescription
import ShakerWorkspace

enum ProofFailure: Error {
    case usage, configuration, badReply, badTree, stale
}

@main struct EditorProof {
    @MainActor static func main() async {
        do { try await prove() } catch {
            FileHandle.standardError.write(Data("Editor proof failed. \(error)\n".utf8))
            exit(1)
        }
    }

    @MainActor private static func prove() async throws {
        guard (3...4).contains(CommandLine.arguments.count) else { throw ProofFailure.usage }
        let registration = CommandLine.arguments.dropFirst(3).first
        let root = URL(fileURLWithPath: CommandLine.arguments[2])
        guard let package = try SwiftPackageFolder(opening: root, includingResources: true) else {
            throw ProofFailure.configuration
        }
        let original = try ProjectContent.read(package)
        guard original.problem == nil, original.documents.count == 1,
              let item = original.items.first(where: {
                  guard let guest = original.guest(for: $0, inventory: package.inventory) else { return false }
                  return registration == nil || registration == guest.id
              }),
              let entry = original.guest(for: item, inventory: package.inventory),
              case .extensionEditor(let id) = item.mode,
              let source = original.sources[item.path] else { throw ProofFailure.configuration }
        let selected = CommandLine.arguments[1]
        let artifact = try selected == "--bundled" ? entry.load(in: package)
            : GuestEditorArtifact(selected: URL(fileURLWithPath: selected))
        let editor = entry.registration
        if entry.id == "MosaicKit.CaptionEditor" {
            try await proveCaption(original, item: item, siteID: id, entry: entry, artifact: artifact)
            return
        }
        var content = original
        let field: String
        let values: [String]
        switch editor.product {
        case "GravityKit":
            field = "gravity"
            values = ["8.5", "9.0", "9.5"]
        case "MosaicKit":
            field = "tiles"
            values = [".C.C./CGCCC/CCCCC/.CCC./..C..", "CC.C./CGCCC/CCCCC/.CCC./..C..",
                      "..CCC/.CCGC/CCCC./.CCCC/..CC."]
        default: throw ProofFailure.configuration
        }
        if original.index.sites.first?.modelType == "Badge" {
            let unrelated = try WasmEditorSession(index: original.index, siteID: id, registration: editor,
                                                  fields: ["caption"])
            do {
                _ = try await GuestEditorRuntime().start(artifact, snapshot: unrelated.snapshot())
                throw ProofFailure.badReply
            } catch GuestEditorFault.declined {}
        }
        func perform(_ step: Int, in session: WasmEditorSession) async throws -> Data {
            let guest = GuestEditorRuntime(deadline: session.deadline)
            let snapshot = try session.snapshot()
            guard let object = try JSONSerialization.jsonObject(with: snapshot) as? [String: Any],
                  object["fields"] as? [String: String] == [field: values[step]] else { throw ProofFailure.badReply }
            let controls = try await guest.start(artifact, snapshot: snapshot)
            let action: GuestEditorControl
            if editor.product == "GravityKit" {
                guard controls.count == 3, controls[0] == .label("Gravity"),
                      controls[1] == .label(values[step] + " m/s²"),
                      case .button(_, "Increase gravity") = controls[2] else { throw ProofFailure.badTree }
                action = controls[2]
            } else {
                guard controls.count > 2, case .swatches(let rows) = controls[2],
                      rows.count == 5, rows.allSatisfy({ $0.count == 5 }),
                      let rotation = controls.first(where: {
                          if case .button(_, "Rotate clockwise") = $0 { return true }
                          return false
                      }) else { throw ProofFailure.badTree }
                let first = rows[0][0]
                let ink = step == 0 ? "navy" : "coral"
                guard first.label == "Row 1, column 1, " + ink,
                      (step == 0 ? first.red < 0.1 : first.red == 1) else { throw ProofFailure.badTree }
                print("Rendered 25 swatches.", first.label)
                action = step == 0 ? first.action : rotation
            }
            do {
                _ = try await guest.activate(.button(id: "unknown", title: "Not in the panel"))
                throw ProofFailure.badTree
            } catch GuestEditorFault.badTree {}
            return try await guest.activate(action)
        }
        for step in 0..<2 {
            let session = try WasmEditorSession(index: content.index, siteID: id, registration: editor, fields: [field])
            let reply = try await perform(step, in: session)
            let review = try session.proposal(reply)
            guard review.field == field, review.previous == values[step], review.value == values[step + 1] else {
                print("Unexpected proposal", review)
                throw ProofFailure.badReply
            }
            let stale = content.replacingSource(at: item.path, with: source + "\n", revision: "stale")
            do {
                _ = try stale.rewrite(reply, from: session)
                throw ProofFailure.stale
            } catch EditableSource.Failure.stale {}
            let change = try content.rewrite(reply, from: session)
            guard change.path == item.path, change.revision == content.revisions[item.path],
                  change.source == source.replacingOccurrences(of: values[0], with: values[step + 1]) else {
                throw ProofFailure.badReply
            }
            do {
                _ = try content.rewrite(reply, from: session)
                throw ProofFailure.badReply
            } catch WasmEditorSession.Failure.consumed {}
            content = content.replacingSource(at: item.path, with: change.source, revision: "step-\(step)")
            print("Changed", change.path, review.previous, "→", review.value)
        }
        let restored = content.replacingSource(at: item.path, with: source, revision: "restored")
        guard restored.sources == original.sources, restored.items == original.items else { throw ProofFailure.badReply }
        print("Restored original source and editor registrations.")

        let preview = try WasmEditorSession(index: original.index, siteID: id, registration: editor,
                                            fields: [field], mode: .preview)
        let expired = GuestEditorRuntime(deadline: .now)
        do {
            _ = try await expired.start(artifact, snapshot: preview.snapshot())
            throw ProofFailure.badReply
        } catch WasmEditorSession.Failure.expired {}
        var draft = SourceDraft(source)
        for step in 0..<2 {
            let reply = try await perform(step, in: preview)
            try preview.stage(reply)
            do {
                _ = try original.rewrite(reply, from: preview)
                throw ProofFailure.badReply
            } catch WasmEditorSession.Failure.reviewRequired {}
        }
        let final = try preview.finishPreview()
        let review = try preview.proposal(final)
        guard review.field == field, review.previous == values[0], review.value == values[2] else {
            throw ProofFailure.badReply
        }
        do {
            _ = try restored.rewrite(final, from: preview)
            throw ProofFailure.stale
        } catch EditableSource.Failure.stale {}
        let change = try original.rewrite(final, from: preview)
        guard change.path == item.path, change.revision == original.revisions[item.path],
              change.source == content.sources[item.path] else { throw ProofFailure.badReply }
        draft.replace(change.source)
        guard draft.canUndo, draft.text != source else { throw ProofFailure.badReply }
        draft.undo()
        guard draft.text == source, !draft.canUndo else { throw ProofFailure.badReply }
        print("Previewed two actions with one field, one review and one Undo.")
    }

    @MainActor private static func proveCaption(
        _ original: ProjectContent, item: ProjectContent.Item, siteID: String,
        entry: GuestEditorCatalog.Entry, artifact: GuestEditorArtifact
    ) async throws {
        guard let tile = original.items.first(where: { $0.registrationID == "MosaicKit.MosaicEditor" }),
              tile.id != item.id, tile.documentID == item.documentID,
              let tileEntry = original.guest(for: tile, inventory: nil), tileEntry.id != entry.id,
              entry.artifactPath == nil || entry.artifactPath == "Resources/MosaicKit/CaptionEditor.wasm",
              let source = original.sources[item.path] else { throw ProofFailure.configuration }
        func session(_ fields: Set<String>, mode: WasmEditorSession.Mode = .singleAction) throws -> WasmEditorSession {
            try WasmEditorSession(index: original.index, siteID: siteID, registration: entry.registration,
                                  fields: fields, mode: mode)
        }
        let unrelated = try session(["tiles"])
        do {
            _ = try await GuestEditorRuntime().start(artifact, snapshot: unrelated.snapshot())
            throw ProofFailure.badReply
        } catch GuestEditorFault.declined {}

        let caption = try session(["caption"], mode: .preview)
        let final = "Cafe\u{301} · 東京 👩🏽‍🎨 \"print\" \\(literal)"
        var previous = "Made by hand"
        for value in ["", String(repeating: "🎨", count: 1_024), final] {
            let guest = GuestEditorRuntime(deadline: caption.deadline)
            let panel = try await guest.start(artifact, snapshot: caption.snapshot())
            guard panel.count == 1, case .textField(_, "Caption", let current) = panel[0],
                  current.utf8.elementsEqual(previous.utf8) else { throw ProofFailure.badTree }
            let reply = try await guest.activate(panel[0], text: value)
            try caption.stage(reply)
            previous = value
        }
        let reply = try caption.finishPreview()
        let proposal = try caption.proposal(reply)
        let tileSession = try WasmEditorSession(index: original.index, siteID: siteID,
                                                registration: tileEntry.registration, fields: ["tiles"])
        do {
            _ = try original.rewrite(reply, from: tileSession)
            throw ProofFailure.badReply
        } catch WasmEditorSession.Failure.wrongGeneration {}
        guard proposal.previous == "Made by hand", proposal.field == "caption",
              proposal.value.utf8.elementsEqual(final.utf8) else { throw ProofFailure.badReply }
        let change = try original.rewrite(reply, from: caption)
        let updated = original.replacingSource(at: item.path, with: change.source, revision: "caption")
        guard let site = updated.index.sites.first(where: { $0.id == siteID }),
              let reopened = site.fields.first(where: { $0.name == "caption" }),
              reopened.value.utf8.elementsEqual(final.utf8),
              change.source == source.replacingOccurrences(of: "Made by hand", with:
                    "Cafe\u{301} · 東京 👩🏽‍🎨 \\\"print\\\" \\\\(literal)") else { throw ProofFailure.badReply }
        var draft = SourceDraft(source)
        draft.replace(change.source)
        draft.undo()
        guard draft.text == source, !draft.canUndo else { throw ProofFailure.badReply }

        let visibility = try session(["showsCaption"])
        let guest = GuestEditorRuntime(deadline: visibility.deadline)
        let panel = try await guest.start(artifact, snapshot: visibility.snapshot())
        guard panel.count == 1, case .toggle(_, "Show caption", true) = panel[0] else { throw ProofFailure.badTree }
        let toggle = try await guest.activate(panel[0])
        let review = try visibility.proposal(toggle)
        guard review.field == "showsCaption", review.previous == "true", review.value == "false",
              try original.rewrite(toggle, from: visibility).source ==
                source.replacingOccurrences(of: "showsCaption: true", with: "showsCaption: false")
        else { throw ProofFailure.badReply }
        print("Badge Caption rejected tile access, reloaded empty and 4,096-byte values, preserved Unicode,",
              "undid one review and separately toggled visibility.")
    }
}
