import Foundation
import ShakerWorkspace
import Testing

private let source = #"""
import SwiftUI
@MainActor
@main public struct MyApp: SwiftUI.App {
    var body: some SwiftUI.Scene { WindowGroup { Text("App only") } }
}
struct Card: View {
    var body: some View { Text("Shared") }
}
#Preview {
    Card()
}
#Preview("Evening 🌙") {
    VStack { Card(); Text("Moonlight") }
}
"""#

@Test func normalRunKeepsTheAppAndPreservesDiagnosticLocations() throws {
    let app = try ProjectPreview.application(source)
    #expect(app.contains("@main public struct MyApp: SwiftUI.App"))
    #expect(app.contains("App only"))
    #expect(app.contains("struct Card: View"))
    #expect(!app.contains("#Preview"))
    #expect(!app.contains("Moonlight"))
    #expect(app.utf8.count == source.utf8.count)
    #expect(app.utf8.indicesOfNewlines == source.utf8.indicesOfNewlines)
}

private extension String.UTF8View {
    var indicesOfNewlines: [Int] {
        enumerated().compactMap { $0.element == 10 ? $0.offset : nil }
    }
}

@Test func eachPreviewHasItsOwnWindowAndSharedDeclarations() throws {
    let options = try ProjectPreview.previews(source)
    try #require(options.map(\.name) == ["Preview 1", "Evening 🌙"])
    for option in options {
        #expect(option.source.contains("@main private struct"))
        #expect(option.source.contains("SwiftUI.WindowGroup"))
        #expect(option.source.contains("struct Card: View"))
        #expect(!option.source.contains("App only"))
        #expect(!option.source.contains("@MainActor"))
        #expect(!option.source.contains("#Preview"))
        #expect(option.source.utf8.indicesOfNewlines.count == source.utf8.indicesOfNewlines.count)
    }
    #expect(!options[0].source.contains("Moonlight"))
    #expect(options[1].source.contains("VStack { Card(); Text(\"Moonlight\") }"))
    #expect(try ProjectPreview.application(options[1].source) == options[1].source)
}

@Test func commentsStringsAndInterpolationsAreNotDeclarations() throws {
    let ordinary = ###"""
    // #Preview { not a preview }
    /* outer /* #Preview { */ @main struct Wrong: App { */
    let escaped = "ignore \"#Preview {\""
    let raw = ##"#Preview("x") { } "##
    let multiline = """
    #Preview {
    """
    let nested = "\(format("a string with } and #Preview"))"
    let regex = #/literal #Preview {2}/#
    let bareRegex = /#Preview\(\)/
    let fraction = 10 / 2
    """###
    #expect(try ProjectPreview.application(ordinary) == ordinary)
    #expect(try ProjectPreview.previews(ordinary).isEmpty)
    let input = ordinary + "\n" + ###"""
    #Preview /* comment */ ( /* ( */ "Pocket" ) {
        Text("}") // } )
        Text(#"raw \#(format("}"))"#)
    }
    """###
    let preview = try #require(try ProjectPreview.previews(input).first)
    #expect(preview.name == "Pocket")
    #expect(preview.source.hasPrefix(ordinary))
    #expect(preview.source.contains(##"Text(#"raw \#(format("}"))"#)"##))
}

@Test func oneLineDeclarationsAndCRLFAreSupported() throws {
    let input = "import SwiftUI; @main struct Demo: App { }; #Preview { Text(\"One\") };\r\n#Preview { Text(\"Two\") }"
    let normal = try ProjectPreview.application(input)
    #expect(normal.contains("@main struct Demo: App { }"))
    #expect(normal.contains("\r\n"))
    let previews = try ProjectPreview.previews(input)
    #expect(previews.map(\.name) == ["Preview 1", "Preview 2"])
    #expect(previews.allSatisfy { !$0.source.contains("Demo: App") })
    #expect(previews.first?.source.contains("} };\r\n") == true)
}

@Test func unsupportedPreviewsStillProduceStrictPickerDiagnostics() throws {
    for invalid in [
        "#Preview()", "#Preview { /* empty */ }",
        "#Preview(\"   \") { Text() }",
        "#Preview(label) { Text() }", "#Preview(\"\\(name)\") { Text() }",
        "#Preview(\"One\", traits: .landscapeLeft) { Text() }", "#Preview { @Previewable @State var x = 1 }",
        "#Preview { Text() }.padding()", "#Preview { x() } extra: { y() }",
        "let x = #Preview { View() }", "struct X { #Preview { View() } }",
        "#if DEBUG\n#Preview { View() }\n#endif", "#Preview { #Preview { x } }",
    ] {
        let wrapped = "let before = 1\n" + invalid + "\nlet after = 2"
        let stripped = try ProjectPreview.application(wrapped)
        #expect(!stripped.contains("#Preview"))
        #expect(stripped.hasPrefix("let before = 1"))
        #expect(stripped.hasSuffix("let after = 2"))
        #expect(stripped.utf8.count == wrapped.utf8.count)
        #expect(try ProjectPreview.declarations(wrapped) == stripped)
        #expect(throws: (any Error).self) { try ProjectPreview.previews(invalid) }
    }
}

@Test func incompletePreviewDelimitersStopAllBuildPaths() {
    for invalid in [
        "#Preview", "#Preview(", "#Preview {", "#Preview { Text(\"oops) }",
        "#Preview { /* unfinished comment }", "#Preview { (x] }",
        "#Preview { " + String(repeating: "{", count: 140),
    ] {
        #expect(throws: (any Error).self) { try ProjectPreview.application(invalid) }
        #expect(throws: (any Error).self) { try ProjectPreview.declarations(invalid) }
        #expect(throws: (any Error).self) { try ProjectPreview.previews(invalid) }
    }
}

@Test func ambiguousEntryPointsAreNeverDeleted() throws {
    for app in [
        "@main enum Driver { static func main() {} }",
        "struct Outer { @main struct Nested: App {} }",
        "@main struct Demo: Other.App {}",
        "@main struct A: App {}\n@main struct B: App {}",
        "#if DEBUG\n@main struct Demo: App {}\n#endif",
    ] {
        let input = app + "\n#Preview { Text(\"one\") }"
        #expect(try ProjectPreview.application(input).hasPrefix(app))
        #expect(throws: (any Error).self) { try ProjectPreview.previews(input) }
    }
}

@Test func manyPreviewsCannotExpandIntoUnboundedOutput() {
    let input = String(repeating: "#Preview { Text() }\n", count: 2000)
    #expect(throws: (any Error).self) { try ProjectPreview.previews(input) }
}

@Test func previewGutterTracksRealDeclarationsAndRepeatedNames() throws {
    let prefix = "// #Preview { hidden() }\r\nlet note = \"🎵 #Preview\"\r\n"
    let line = "#Preview(\"Card\") { A() }; #Preview(\"Card\") { B() }\r\n"
    let source = prefix + line + "#Preview { C() }"
    let choices = try ProjectPreview.choices(in: source)
    #expect(choices.map(\.line) == [3, 3, 4])
    #expect(choices.map(\.index) == [0, 1, 2])
    #expect(choices.map(\.label) == ["Card · 1", "Card · 2", "Preview 3"])
    let second = try ProjectPreview.preview(source, index: choices[1].index)
    #expect(second.source.contains("B()"))
    #expect(!second.source.contains("A()") && !second.source.contains("C()"))
    #expect(throws: (any Error).self) { try ProjectPreview.choices(in: source + "\n#Preview {") }
    #expect(throws: (any Error).self) { try ProjectPreview.preview(prefix + line, index: 2) }
    let many = String(repeating: "#Preview { Text() }\n", count: 2000)
    #expect(try ProjectPreview.choices(in: many).last?.line == 2000)
    #expect(try ProjectPreview.preview(many, index: 1999).name == "Preview 2000")
}

@Test func malformedPreviewIncludesItsLineAndLeavesOtherTextAlone() throws {
    let code = "import SwiftUI\n// no macros\n#Preview(traits: .sizeThatFitsLayout) { Card() }"
    do {
        _ = try ProjectPreview.previews(code)
        Issue.record("Expected an unsupported trait diagnostic")
    } catch {
        #expect(error.localizedDescription.contains("Line 3"))
        #expect(error.localizedDescription.contains("traits"))
    }
    let editing = "struct Unfinished {"
    #expect(try ProjectPreview.application(editing) == editing)
    #expect(try ProjectPreview.previews(editing).isEmpty)
}

@Test func declarationsKeepSharedTypesAndRemoveAllCompanionEntryPoints() throws {
    let input = source + "\r\n@main struct Second: App { }\r\n"
    let declarations = try ProjectPreview.declarations(input)
    #expect(declarations.contains("import SwiftUI"))
    #expect(declarations.contains("struct Card: View"))
    #expect(declarations.contains("Shared"))
    #expect(!declarations.contains("@main"))
    #expect(!declarations.contains("@MainActor"))
    #expect(!declarations.contains("#Preview"))
    #expect(!declarations.contains("Moonlight"))
    #expect(declarations.utf8.count == input.utf8.count)
    #expect(declarations.utf8.indicesOfNewlines == input.utf8.indicesOfNewlines)
    #expect(declarations.hasSuffix("\r\n"))
    #expect(throws: (any Error).self) { try ProjectPreview.previews(input) }
}

@Test func companionFilesKeepCommentsStringsAndRejectUnrecognizedEntries() throws {
    let ordinary = #"""
    // @main struct Wrong: App {}
    let text = "#Preview { } @main"
    struct ViewOnly {}
    """#
    #expect(try ProjectPreview.declarations(ordinary) == ordinary)
    #expect(try ProjectPreview.declarations("struct Editing {") == "struct Editing {")
    for invalid in ["@main enum Driver {}", "struct Outer { @main struct App: SwiftUI.App {} }",
                    "#if DEBUG\n@main struct Demo: App {}\n#endif", "#Preview {"] {
        #expect(throws: (any Error).self) { try ProjectPreview.declarations(invalid) }
    }
}

@Test func namedPreviewInAViewOnlyFileSuppliesTheSoleEntryPoint() throws {
    let app = ProjectPreviewFixture.entry, card = ProjectPreviewFixture.companion
    let normal = try [app, card].map(ProjectPreview.application).joined(separator: "\n")
    #expect(normal.contains("Morning in the app"))
    #expect(!normal.contains("Evening in the preview"))
    let named = try #require(try ProjectPreview.previews(card).first)
    #expect(named.name == "Evening")
    let prepared = try ProjectPreview.declarations(app) + "\n" + named.source
    #expect(prepared.contains("Evening in the preview"))
    #expect(!prepared.contains("Morning in the app"))
    for text in [normal, prepared] {
        #expect(text.contains("enum Greeting {"))
        #expect(text.contains("struct GreetingCard: View"))
        #expect(text.contains("Text(Greeting.note)"))
        #expect(text.components(separatedBy: "@main").count == 2)
        #expect(!text.contains("#Preview"))
    }
}

@Test func normalRunStripsConditionalPreviewsAndWidgetClosures() throws {
    let code = #"""
    @main struct Day: App { }
    // Keep this comment between the declarations.
    #if DEBUG
    #Preview("Day", traits: .fixedLayout(width: 100, height: 200)) {
        @Previewable @State var active = true
        Text("This disappears")
    }
    #else
    #Preview(as: .systemSmall) { MyWidget() }
    timeline: {
        Entry(title: "}")
    }
    #endif
    #Preview(name) { Text("Hidden") }.padding()
    struct Kept { }
    """#
    let app = try ProjectPreview.application(code)
    let declarations = try ProjectPreview.declarations(code)
    #expect(app.contains("@main struct Day"))
    #expect(!declarations.contains("@main"))
    for stripped in [app, declarations] {
        #expect(stripped.utf8.indicesOfNewlines == code.utf8.indicesOfNewlines)
        #expect(stripped.utf8.count == code.utf8.count)
        for unexpected in ["#Preview", "This disappears", "@Previewable", "MyWidget", "timeline:", "Entry(", ".padding"] {
            #expect(!stripped.contains(unexpected))
        }
        for expected in ["// Keep this comment", "#if DEBUG", "#else", "#endif", "struct Kept { }"] {
            #expect(stripped.contains(expected))
        }
    }
    #expect(throws: (any Error).self) { try ProjectPreview.previews(code) }
}

@Test func slashOperatorsAndBareRegexesCanShareTheSameLine() throws {
    let shared = #"""
    let divide: (Int, Int) -> Int = (/)
    let quotient = values.reduce(1, /); let pattern = /(a)/
    let pair = (left: /, right: (/))
    let other: (Int, Int) -> Int = /
    let regexes = (/(a)/, /#Preview[{}]/, /a\/b/)
    let after = 10 / 2
    """#
    let code = shared + "\n" + #"""
    #Preview("Example") {
        let transform: (Int, Int) -> Int = (/)
        Text("\(values.reduce(1, /))")
    }
    struct Kept { var body: some View { Text("After") } }
    """#
    let preview = try #require(try ProjectPreview.previews(code).first)
    #expect(preview.source.contains("values.reduce(1, /)"))
    #expect(preview.source.contains("let transform"))
    for prepared in [try ProjectPreview.application(code), try ProjectPreview.declarations(code), preview.source] {
        #expect(prepared.hasPrefix(shared))
        #expect(prepared.hasSuffix(#"struct Kept { var body: some View { Text("After") } }"#))
    }
    let inline = #"let f: (Int, Int) -> Int = /; #Preview { Text("a/b") }"#
    let app = try ProjectPreview.application(inline)
    #expect(app.hasPrefix("let f: (Int, Int) -> Int = /;"))
    #expect(!app.contains("#Preview"))
}
