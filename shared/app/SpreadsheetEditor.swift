#if canImport(ShakerEditor) && canImport(ShakerMedia)
import Foundation
import ShakerEditor
import ShakerMedia
import SwiftUI
#if canImport(AppKit)
import AppKit
#endif

/// Edits are authored on the original row addresses. The visible order,
/// selection and formula draft stay local to this editor window.
@MainActor struct SpreadsheetEditor: Editor {
    let editing: EditorBinding<Spreadsheet>
    let pendingInput: PendingEditorInput?

    struct Draft {
        let original: Spreadsheet
        let sheet: Int
        let address: String
        var input: String
    }

    struct Snapshot: Sendable {
        let model: Spreadsheet
        let grid: Spreadsheet.Calculation
    }
    enum Panel: String { case range, format, tools, files }

    @State var tab = 0
    @State var viewport = SheetAddress(row: 1, column: 1)
    @State var anchor: SheetAddress?
    @State var draft: Draft?
    @State var snapshot: Snapshot?
    @State var issue: String?
    @State var jump = ""
    @State var editingAddress = false
    @State var panel: Panel?
    @State var pasteText = ""
    @State var pasteTarget: Spreadsheet?
    @State var copyText: String?
    @State var copied: Spreadsheet.CopiedCells?
    @State var converted: Int?
    @State var rename = ""
    @State var filter = ""
    @State var ordering = SheetOrdering()
    @State var review: ImportPreview?
    @State var pending: Task<Void, Never>?
    @State var exact = false
    @State var needsProtection = true
    @State var exportReview: ExportReview?
    @FocusState var gridFocused: Bool
    @FocusState var formulaFocused: Bool
    @State var entrySelection: TextSelection?
    #if canImport(AppKit) || canImport(UIKit)
    @State private var formulaRequest: UUID?
    #endif
    @State private var overGrid = false

    init(editing: EditorBinding<Spreadsheet>) { self.init(editing: editing, pendingInput: nil) }
    init(editing: EditorBinding<Spreadsheet>, pendingInput: PendingEditorInput?) {
        self.editing = editing
        self.pendingInput = pendingInput
    }

    var book: Spreadsheet { editing.wrappedValue }
    var display: Spreadsheet { review?.incoming.model ?? book }
    var index: Int { min(max(0, tab), max(0, display.sheets.count - 1)) }
    var page: Worksheet { display.sheets[index] }
    // A merged header can span several pages. Moving the viewport must
    // keep those pages reachable while edits still target the first cell.
    var point: SheetAddress { page.contentAddress(at: viewport) }
    var current: String { point.name }
    var title: String { anchor.map { $0.name + ":" + current } ?? current }
    var input: String { page.cell(at: current)?.input ?? "" }

    var body: some View {
        let model = display
        return Group {
            if model.sheets.isEmpty {
                Text("Add a worksheet to start editing.")
            } else {
                GeometryReader { proxy in
                    let compact = proxy.size.width < 520
                    VStack(spacing: 6) {
                        if review == nil && pending == nil {
                            toolbar(compact: compact).disabled(pasteTarget != nil)
                            formulaBar(compact: compact).disabled(pasteTarget != nil)
                        } else if review != nil {
                            HStack {
                                Text("Preview").font(.headline)
                                Text(verbatim: page.name).lineLimit(1)
                                Spacer()
                                Button("Cancel") { cancelImport() }
                                    .accessibilityIdentifier("spreadsheet-import-cancel")
                            }.frame(minHeight: 36)
                        }
                        if let issue {
                            Text(verbatim: issue).font(.callout).foregroundColor(.red)
                                .lineLimit(3).accessibilityIdentifier("spreadsheet-issue")
                        } else if pendingInput?.asking == true {
                            Text(pasteTarget == nil ? "Apply this cell or cancel the edit before closing."
                                 : "Apply the paste or cancel it before closing.")
                                .font(.callout).foregroundColor(.orange)
                                .accessibilityIdentifier("spreadsheet-finish-edit")
                        }
                        if pending != nil {
                            ProgressView("Opening workbook…")
                            Button("Cancel") { cancelImport() }.accessibilityIdentifier("spreadsheet-cancel-opening")
                            Spacer()
                        } else if let review {
                            workspace(review.incoming.grid, size: proxy.size)
                        } else if let snapshot, snapshot.model == model {
                            workspace(snapshot.grid, size: proxy.size)
                        } else if issue == nil {
                            ProgressView("Calculating…").frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                        if pending == nil { tabs(model).disabled(pasteTarget != nil) }
                    }
                    .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top)
                }
                .padding(8)
            }
        }
        .task(id: model) {
            guard review == nil, snapshot?.model != model else { return }
            do {
                let grid = try await officeFileWork { try model.calculated() }
                guard !Task.isCancelled else { return }
                snapshot = Snapshot(model: model, grid: grid)
            } catch {
                if !Task.isCancelled { issue = error.localizedDescription }
            }
        }
        .onChange(of: book) { _, _ in
            review?.stale = true
            exact = false
            needsProtection = true
        }
        .onChange(of: draft != nil || pasteTarget != nil) { _, active in pendingInput?.update(active) }
        .onDisappear { pending?.cancel(); pending = nil; pendingInput?.update(false) }
    }

    private func toolbar(compact: Bool) -> some View {
        HStack(spacing: 6) {
            tool(.range, title: anchor == nil ? "Range" : "End")
            tool(.format, title: "Format")
            tool(.tools, title: "Tools")
            tool(.files, title: "Files")
            Spacer(minLength: 0)
            if !compact, let snapshot, snapshot.model == book {
                Button("Copy") { copySelection(snapshot.grid) }
                    .accessibilityIdentifier("spreadsheet-copy")
                Button("Paste") { openPaste() }
                    .accessibilityIdentifier("spreadsheet-paste")
            }
        }
        .buttonStyle(.bordered).lineLimit(1)
        .disabled(draft != nil)
        .frame(minHeight: 34)
    }

    private func tool(_ target: Panel, title: String) -> some View {
        Button {
            issue = nil
            copyText = nil
            converted = nil
            exact = false
            editingAddress = false
            if target == .range {
                if anchor != nil { anchor = nil; panel = nil }
                else { anchor = point; panel = .range }
            } else {
                panel = panel == target ? nil : target
                rename = page.name
            }
        } label: {
            Text(verbatim: title).font(.subheadline.bold())
                .foregroundColor(panel == target ? Color.white : Color.primary)
                .padding(.horizontal, 9).frame(minHeight: 35)
                .background(panel == target ? Color.accentColor : Color.secondary.opacity(0.11))
                .cornerRadius(7)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("spreadsheet-" + target.rawValue)
    }

    @ViewBuilder private func workspace(_ grid: Spreadsheet.Calculation, size: CGSize) -> some View {
        let rows = ordering.indices(grid, sheet: index, page: page)
        // In a short window, stacking the inspector below the grid can
        // leave room for the paging arrows but no rows to edit.
        let sideBySide = size.width >= 720 || (size.width >= 520 && size.height < 400)
        if sideBySide, let panel {
            HStack(alignment: .top, spacing: 10) {
                content(grid, rows: rows, compact: false).disabled(pasteTarget != nil)
                inspector(panel, grid).frame(width: 270).disabled(draft != nil)
            }
        } else {
            content(grid, rows: rows, compact: size.width < 520).disabled(pasteTarget != nil)
            if let panel {
                Divider()
                inspector(panel, grid).frame(height: min(318, max(114, (size.height - 148) * 0.52)))
                    .disabled(draft != nil)
            }
        }
    }

    @ViewBuilder private func formulaBar(compact: Bool) -> some View {
        if editingAddress {
            HStack {
                TextField("Cell address", text: $jump)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(goTo)
                    .accessibilityIdentifier("spreadsheet-address")
                Button("Go", action: goTo).buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("spreadsheet-go")
                Button("Cancel") { editingAddress = false; issue = nil }
            }
        } else {
            let original = book
            let address = current
            let sheet = index
            let text = input
            let entry = Binding<String>(get: { draft?.input ?? text }, set: { value in
                // A native TextField can write its current value back while
                // moving focus or selection. Only edits start a draft.
                guard value != (draft?.input ?? text) else { return }
                #if canImport(AppKit)
                // A subsequent keystroke supersedes the initial placement.
                formulaRequest = nil
                #endif
                if draft == nil { draft = Draft(original: original, sheet: sheet, address: address, input: value) }
                else { draft?.input = value }
            })
            HStack(spacing: compact ? 5 : 9) {
                Button {
                    jump = current
                    editingAddress = true
                } label: {
                    Text(verbatim: title).font(.subheadline.bold()).monospacedDigit()
                        .foregroundColor(.accentColor).lineLimit(1).minimumScaleFactor(0.7)
                        .frame(minWidth: compact ? 30 : 52, minHeight: 34)
                }
                .buttonStyle(.plain).disabled(draft != nil)
                .accessibilityLabel("Go to cell \(title)")
                .accessibilityIdentifier("spreadsheet-selection")
                if !compact { Text("ƒx").italic().foregroundColor(.secondary) }
                TextField("Value or =formula", text: entry, selection: $entrySelection)
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                    .focused($formulaFocused)
                    .onKeyPress { key in formulaKey(key) }
                    .onSubmit { _ = advance(1, 0) }
                    .accessibilityLabel("Cell value or formula")
                    .accessibilityIdentifier("spreadsheet-formula")
                    #if canImport(AppKit) || canImport(UIKit)
                    // Let the grid or the old field finish resigning first.
                    // Claim focus once, then position the native editor's caret.
                    .task(id: formulaRequest) { @MainActor in
                        guard let token = formulaRequest else { return }
                        await Task.yield()
                        guard !Task.isCancelled, formulaRequest == token, current == address, index == sheet else { return }
                        formulaFocused = true
                        #if !canImport(AppKit)
                        await Task.yield()
                        guard !Task.isCancelled, formulaRequest == token else { return }
                        formulaRequest = nil
                        guard current == address, index == sheet, formulaFocused else { return }
                        let value = draft?.input ?? text
                        entrySelection = draft == nil
                            ? TextSelection(range: value.startIndex..<value.endIndex)
                            : TextSelection(insertionPoint: value.endIndex)
                        #endif
                    }
                    #if canImport(AppKit)
                    .background {
                        if let token = formulaRequest, formulaFocused {
                            FormulaSelection { field in
                                let value = draft?.input ?? text
                                guard formulaRequest == token, current == address, index == sheet, formulaFocused,
                                      field.string.utf8.elementsEqual(value.utf8) else { return }
                                formulaRequest = nil
                                guard !field.hasMarkedText() else { return }
                                let start = draft == nil ? value.startIndex : value.endIndex
                                let range = start..<value.endIndex
                                entrySelection = draft == nil
                                    ? TextSelection(range: range)
                                    : TextSelection(insertionPoint: start)
                                let target = NSRange(range, in: value)
                                if field.selectedRange() != target { field.setSelectedRange(target) }
                            }
                            .allowsHitTesting(false)
                            .onDisappear { if formulaRequest == token { formulaRequest = nil } }
                        }
                    }
                    #endif
                    #else
                    // An Isomer selection report can still refer to the old cell.
                    .id(address)
                    #endif
                if draft != nil {
                    Button("Cancel", action: cancelInput)
                        .accessibilityIdentifier("spreadsheet-cancel")
                }
                Button("Apply") { _ = applyInput() }
                    .buttonStyle(.borderedProminent)
                    .disabled(draft == nil)
                    .accessibilityIdentifier("spreadsheet-apply")
            }
            .lineLimit(1)
            .frame(minHeight: 34)
        }
    }

    private func content(_ grid: Spreadsheet.Calculation, rows: [Int], compact: Bool) -> some View {
        VStack(spacing: 4) {
            if ordering.active {
                HStack {
                    Text(verbatim: ordering.label).font(.caption).lineLimit(1)
                    Spacer()
                    Button("Reset View") { ordering = SheetOrdering(); anchor = nil }
                        .accessibilityIdentifier("spreadsheet-reset-view")
                }
            }
            let notices = grid.warnings.count + display.warnings.count
            if review == nil && panel != .files && notices > 0 {
                Button(notices == 1 ? "Review 1 notice" : "Review \(notices) notices") { panel = .files; exact = false }
                    .font(.caption)
                    .accessibilityIdentifier("spreadsheet-notices")
            }
            if issue == nil, let warning = grid.warning(sheet: index, address: current) {
                Text(verbatim: warning).font(.callout).foregroundColor(.orange)
                    .lineLimit(2).accessibilityIdentifier("spreadsheet-warning")
            }
            SpreadsheetGrid(page: page, sheet: index, grid: grid, date1904: display.date1904,
                            rows: rows, viewport: viewport, point: point, anchor: anchor, compact: compact, select: activate)
                #if canImport(AppKit) || canImport(UIKit)
                .focusable()
                #elseif os(Linux) || os(Windows)
                .onHover { overGrid = $0 }
                #endif
                .focused($gridFocused)
                .onKeyPress { key in gridKey(key, rows) }
        }
    }

    private func tabs(_ model: Spreadsheet) -> some View {
        HStack(spacing: 7) {
            if review == nil {
            Button {
                var n = model.sheets.count + 1
                let names = Set(model.sheets.map { $0.name.lowercased() })
                while names.contains("sheet\(n)") { n += 1 }
                if commit(model, { try $0.addingSheet(named: "Sheet\(n)") }) { showSheet(model.sheets.count) }
            } label: {
                Image(systemName: "plus").frame(width: 30, height: 24)
            }
            .buttonStyle(.bordered).disabled(model.sheets.count >= Spreadsheet.sheetLimit || draft != nil)
            .accessibilityLabel("Add sheet").accessibilityIdentifier("spreadsheet-add-sheet")
            }
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    HStack(spacing: 4) {
                        ForEach(model.sheets.indices, id: \.self) { i in
                            Button { if applyInput() { showSheet(i) } } label: {
                                Text(verbatim: model.sheets[i].name)
                                    .font(.subheadline.bold())
                                    .foregroundColor(i == index ? Color.accentColor : Color.secondary)
                                    .padding(.horizontal, 14).frame(height: 35)
                                    .background(Color.accentColor.opacity(i == index ? 0.13 : 0))
                                    .cornerRadius(6)
                            }
                            .buttonStyle(.plain)
                            .accessibilityValue(Text(i == index ? "Active" : ""))
                            .accessibilityIdentifier("spreadsheet-tab-\(i + 1)").id(i)
                        }
                    }
                }
                .onChange(of: index) { _, i in proxy.scrollTo(i, anchor: .center) }
            }
        }
        .frame(height: 39)
    }

    func showSheet(_ i: Int) {
        entrySelection = nil
        formulaFocused = false
        tab = i
        viewport = SheetAddress(row: 1, column: 1)
        anchor = nil
        panel = review == nil ? nil : .files
        exact = false
        needsProtection = true
        ordering = SheetOrdering()
        filter = ""
        pasteText = ""
        copyText = nil
        editingAddress = false
        issue = nil
    }

    private func goTo() {
        guard let address = SheetAddress(jump.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            issue = SpreadsheetFailure.address.localizedDescription
            return
        }
        select(address)
        ordering = SheetOrdering()
    }

    private func activate(_ address: SheetAddress) {
        // A second press starts entry without summoning a software keyboard
        // every time someone inspects a cell.
        if address == viewport && anchor == nil && draft == nil && !editingAddress
            && review == nil && pasteTarget == nil {
            editValue(input)
        } else {
            // On renderers where only fields can receive key presses, a
            // mouse selection also prepares the formula field for typing.
            // A finger still selects without raising a software keyboard.
            #if os(WASI)
            let typing = BrowserProjectHost.service?.mouseActivation() == true
            #else
            let typing = overGrid
            #endif
            select(address, editingNext: typing && anchor == nil && review == nil && pasteTarget == nil)
        }
    }

    private func editValue(_ text: String, replacing: Bool = false) {
        gridFocused = false
        #if canImport(AppKit) || canImport(UIKit)
        formulaRequest = UUID()
        #else
        formulaFocused = true
        entrySelection = replacing
            ? TextSelection(insertionPoint: text.endIndex)
            : TextSelection(range: text.startIndex..<text.endIndex)
        #endif
    }

    private func cancelInput() {
        draft = nil
        issue = nil
        entrySelection = nil
        formulaFocused = false
        gridFocused = true
    }

    private func formulaKey(_ key: KeyPress) -> KeyPress.Result {
        guard key.modifiers.intersection([.command, .option, .control]).isEmpty else { return .ignored }
        let shift = key.modifiers.contains(.shift)
        switch key.key {
        case .escape:
            cancelInput()
            return .handled
        case .tab: return advance(0, shift ? -1 : 1)
        case .return: return advance(shift ? -1 : 1, 0)
        case .delete, .deleteForward:
            guard draft == nil, let selection = entrySelection else { return .ignored }
            let text = input
            guard selection == TextSelection(range: text.startIndex..<text.endIndex) else { return .ignored }
            return clearSelection()
        case .upArrow where !shift: return advance(-1, 0)
        case .downArrow where !shift: return advance(1, 0)
        case .leftArrow, .rightArrow:
            // Preserve native caret motion as soon as someone starts editing
            // or puts the insertion point inside the text.
            guard !shift, draft == nil, let selection = entrySelection else { return .ignored }
            let text = input
            guard selection == TextSelection(range: text.startIndex..<text.endIndex) else { return .ignored }
            return advance(0, key.key == .leftArrow ? -1 : 1)
        default: return .ignored
        }
    }

    private func clearSelection() -> KeyPress.Result {
        guard let snapshot, snapshot.model == book, review == nil, draft == nil else { return .ignored }
        update(book, snapshot.grid) { $0.content = .blank }
        return .handled
    }

    private func gridKey(_ key: KeyPress, _ rows: [Int]) -> KeyPress.Result {
        guard !formulaFocused, !editingAddress, pasteTarget == nil,
              key.modifiers.intersection([.command, .option, .control]).isEmpty else { return .ignored }
        switch key.key {
        case .return where review == nil:
            editValue(input)
            return .handled
        case .delete, .deleteForward:
            return clearSelection()
        case .escape where anchor != nil:
            anchor = nil
            panel = nil
            return .handled
        case .upArrow, .downArrow, .leftArrow, .rightArrow:
            if key.modifiers.contains(.shift), anchor == nil, review == nil { anchor = point }
            let dr = key.key == .upArrow ? -1 : key.key == .downArrow ? 1 : 0
            let dc = key.key == .leftArrow ? -1 : key.key == .rightArrow ? 1 : 0
            return move(rows, dr, dc)
        default:
            guard review == nil, draft == nil, !key.characters.isEmpty,
                  !key.characters.unicodeScalars.contains(where: {
                      $0.properties.generalCategory == .control || $0.properties.generalCategory == .privateUse
                  }) else { return .ignored }
            draft = Draft(original: book, sheet: index, address: current, input: key.characters)
            editValue(key.characters, replacing: true)
            return .handled
        }
    }

    private func advance(_ dr: Int, _ dc: Int) -> KeyPress.Result {
        guard let snapshot, snapshot.model == book, review == nil, pasteTarget == nil else { return .ignored }
        let rows = ordering.indices(snapshot.grid, sheet: index, page: page)
        return move(rows, dr, dc, editingNext: true)
    }

    private func move(_ rows: [Int], _ dr: Int, _ dc: Int, editingNext: Bool = false) -> KeyPress.Result {
        guard let i = rows.firstIndex(of: point.row) else { return .ignored }
        let merged = page.mergedRange(at: current)
        var target = i + dr, column = point.column + dc
        while rows.indices.contains(target), (1...Spreadsheet.columnLimit).contains(column) {
            let address = SheetAddress(row: rows[target], column: column)
            if merged == nil || page.mergedRange(at: address.name) != merged {
                select(address, editingNext: editingNext)
                return .handled
            }
            target += dr
            column += dc
        }
        if editingNext, applyInput() { return dc == 0 ? .handled : .ignored }
        return .handled
    }

    func select(_ address: SheetAddress, editingNext: Bool = false) {
        guard pasteTarget == nil, applyInput() else { return }
        copyText = nil
        converted = nil
        viewport = address
        editingAddress = false
        if editingNext { editValue(input) }
        else {
            entrySelection = nil
            formulaFocused = false
            gridFocused = true
        }
        issue = nil
    }

    func applyInput() -> Bool {
        guard let entry = draft else { return true }
        guard commit(entry.original, { original in
            let cell = original.sheets[entry.sheet].cell(at: entry.address)
            if entry.input == (cell?.input ?? "") { return original }
            let value = SheetCell(entry.address, .parse(entry.input), style: cell?.style ?? SheetStyle(), link: cell?.link)
            return try original.setting(value, in: entry.sheet)
        }) else { return false }
        draft = nil
        entrySelection = nil
        formulaFocused = false
        return true
    }

    @discardableResult
    func commit(_ original: Spreadsheet, _ change: (Spreadsheet) throws -> Spreadsheet) -> Bool {
        guard original == book else {
            issue = "The workbook changed. Cancel this edit and try again with the latest cells."
            return false
        }
        do {
            let next = try change(original)
            if next != original {
                _ = try next.swiftSource()
                editing.wrappedValue = next
            }
            issue = nil
            return true
        } catch {
            issue = error.localizedDescription
            return false
        }
    }
}

#if canImport(AppKit)
/// SwiftUI can report focus before AppKit has attached the field editor
/// and installed its default selection. Only the formula field in this
/// window may consume a request. The marker leaves after one placement.
@MainActor private struct FormulaSelection: NSViewRepresentable {
    let place: @MainActor (NSTextView) -> Void

    final class Marker: NSView {
        var place: (@MainActor (NSTextView) -> Void)?
        private var scheduled = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self, name: NSWindow.didUpdateNotification, object: nil)
            guard let window else { return }
            NotificationCenter.default.addObserver(self, selector: #selector(updated(_:)),
                                                   name: NSWindow.didUpdateNotification, object: window)
            schedule()
        }

        @objc private func updated(_ notification: Notification) { schedule() }

        func schedule() {
            guard !scheduled else { return }
            scheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.scheduled = false
                guard let window = self.window, window.isKeyWindow,
                      let editor = window.firstResponder as? NSTextView, editor.isFieldEditor, editor.isEditable,
                      editor.convert(editor.visibleRect, to: self).intersects(self.bounds) else { return }
                self.place?(editor)
            }
        }
    }

    func makeNSView(context: Context) -> Marker { Marker() }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: Marker, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }

    func updateNSView(_ marker: Marker, context: Context) {
        marker.place = place
        marker.schedule()
    }
}
#endif
#endif
