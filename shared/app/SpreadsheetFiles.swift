#if canImport(ShakerEditor) && canImport(ShakerMedia)
import Foundation
import ShakerEditor
import ShakerMedia
import SwiftUI

extension SpreadsheetEditor {
    struct ExportReview {
        let model: Spreadsheet
        let warning: String?
    }

    struct ImportPreview {
        let original: Spreadsheet
        let savedTab: Int
        let savedPoint: SheetAddress
        let incoming: Snapshot
        let format: String
        var stale = false
    }

    @ViewBuilder
    func fileControls(_ grid: Spreadsheet.Calculation) -> some View {
        if let review { previewControls(review) }
        else {
            let model = book
            let sheet = index
            let protect = !exact
            // A modified Group has no layout of its own. These controls and
            // their changing file-status labels each need a measured row.
            VStack(alignment: .leading, spacing: 12) {
                if !model.warnings.isEmpty || !grid.warnings.isEmpty {
                    notices(model.warnings + grid.warnings)
                    Divider()
                }
                OfficeImportButton(label: "Import Excel…", format: .xlsx) { data in
                    open(data, format: "Excel", original: model)
                }
                OfficeImportButton(label: "Import CSV…", format: .csv) { data in open(data, format: "CSV", original: model) }
                OfficeImportButton(label: "Import TSV…", format: .tsv) { data in open(data, format: "TSV", original: model) }
                Text("Review before replacing the workbook. CSV and TSV import as text. Select a range and choose Convert to Numbers for calculations.")
                    .font(.caption).foregroundColor(.secondary)
                Divider()
                if let exportReview, exportReview.model == model {
                    if let warning = exportReview.warning {
                        Text(verbatim: warning).font(.callout).foregroundColor(.orange)
                            .accessibilityIdentifier("spreadsheet-excel-warning")
                    }
                    OfficeExportButton(label: "Export Excel", filename: "Workbook.xlsx") { try model.xlsx() }
                } else {
                    ProgressView("Checking formulas…")
                }
                Text("Includes all sheets and cell links. Other apps may run formulas that Shaker can only display. Export formulas you trust.")
                    .font(.caption).foregroundColor(.secondary)
                Divider()
                Text(verbatim: "Values from " + page.name).font(.headline)
                Text("One sheet in source order, including filtered rows. Dates and times use ISO text. Formatting, links and formulas are left out.")
                    .font(.caption).foregroundColor(.secondary)
                if needsProtection {
                    Text(protect ? "An apostrophe will protect text that could run as a formula." :
                            "Exact text can run as formulas when opened in another app. Use only with trusted data.")
                        .font(.callout).foregroundColor(.orange)
                        .accessibilityIdentifier("spreadsheet-text-warning")
                    Button(protect ? "Use Exact Text" : "Protect Text") { exact.toggle() }
                        .accessibilityIdentifier("spreadsheet-exact")
                }
                OfficeExportButton(label: "Export CSV", filename: "Sheet.csv") {
                    try model.delimited(sheet: sheet, protectText: protect)
                }
                OfficeExportButton(label: "Export TSV", filename: "Sheet.tsv") {
                    try model.delimited(sheet: sheet, delimiter: "\t", protectText: protect)
                }
            }
            .task(id: model) {
                do {
                    let warning = try await officeFileWork { model.excelExportWarning }
                    if !Task.isCancelled { exportReview = ExportReview(model: model, warning: warning) }
                } catch {
                    if !Task.isCancelled { issue = error.localizedDescription }
                }
            }
            .task(id: ProtectionCheck(model: model, sheet: sheet)) {
                do {
                    let needed = try await officeFileWork { model.needsTextProtection(sheet: sheet) }
                    if !Task.isCancelled { needsProtection = needed }
                } catch { needsProtection = true }
            }
        }
    }

    private struct ProtectionCheck: Equatable {
        let model: Spreadsheet
        let sheet: Int
    }

    private func notices(_ messages: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Workbook notices").font(.subheadline.bold())
            ForEach(messages.indices, id: \.self) { i in
                Text(verbatim: messages[i]).font(.caption).foregroundColor(.orange)
            }
        }
    }

    private func open(_ data: Data, format: String, original: Spreadsheet) {
        guard pending == nil, review == nil, panel == .files else { return }
        let savedTab = index
        let savedPoint = viewport
        issue = nil
        pending = Task { @MainActor in
            defer { if !Task.isCancelled { pending = nil } }
            do {
                let incoming = try await officeFileWork {
                    let model: Spreadsheet
                    if format == "Excel" { model = try Spreadsheet.importingExcel(data) }
                    else { model = try Spreadsheet.importingDelimited(data, delimiter: format == "CSV" ? "," : "\t") }
                    _ = try model.swiftSource()
                    return try Snapshot(model: model, grid: model.calculated())
                }
                guard !Task.isCancelled else { return }
                review = ImportPreview(original: original, savedTab: savedTab, savedPoint: savedPoint,
                                       incoming: incoming, format: format)
                showSheet(0)
                panel = .files
            } catch {
                if !Task.isCancelled { issue = error.localizedDescription }
            }
        }
    }

    func cancelImport() {
        pending?.cancel()
        pending = nil
        issue = nil
        if let saved = review {
            review = nil
            showSheet(saved.savedTab)
            viewport = saved.savedPoint
        }
    }

    private func previewControls(_ candidate: ImportPreview) -> some View {
        let source = candidate.incoming.model
        let cells = source.sheets.reduce(0) { $0 + $1.cells.count }
        let warnings = source.warnings + candidate.incoming.grid.warnings
        let stale = candidate.stale || candidate.original != book
        return VStack(alignment: .leading, spacing: 12) {
            Text("Review \(candidate.format)").font(.headline)
                .accessibilityIdentifier("spreadsheet-review")
            Text("\(source.sheets.count) sheets · \(cells) cells").font(.subheadline)
            if stale {
                Text("The workbook changed. Cancel and open the file again to review it against the latest version.")
                    .foregroundColor(.orange).accessibilityIdentifier("spreadsheet-import-stale")
            } else {
                Text("Replace all \(candidate.original.sheets.count) existing sheets with this preview in one undoable edit. The imported file stays unchanged.")
                    .font(.callout)
                if candidate.format != "Excel" {
                    Text("Values were read as literal text.").font(.caption).foregroundColor(.secondary)
                }
                if !warnings.isEmpty { notices(warnings) }
                Button("Replace Workbook") {
                    guard !candidate.stale, review != nil else { return }
                    if commit(candidate.original, { _ in source }) {
                        // The preview and the saved workbook have the same
                        // task ID, so reuse the grid calculated for review.
                        snapshot = candidate.incoming
                        review = nil
                        panel = nil
                        exact = false
                    }
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("spreadsheet-import-replace")
            }
        }
    }
}
#endif
