import Foundation
import Testing

@Test func mobileArgumentsRequireAnExplicitDisposableSerial() throws {
    let env = ["PROOF_ANDROID_SERIAL": "192.0.2.1:5555"]
    let defaults = try MobileChecks([], environment: env)
    #expect(defaults.targets == [.android, .ios])
    let staged = try MobileChecks(["android", "--edit-only", "--apk", "my app.apk", "--review", "results", "--commit", "abc"],
                                  environment: env)
    #expect(staged.targets == [.android])
    #expect(staged.editOnly)
    #expect(staged.apk?.lastPathComponent == "my app.apk")
    #expect(staged.review?.lastPathComponent == "results")
    #expect(staged.commit == "abc")
    let ios = try MobileChecks(["ios"], environment: ["E2E_IOS_IPA": "app.ipa", "E2E_IOS_DEVICE": "iPhone 17"])
    #expect(ios.ipa?.lastPathComponent == "app.ipa")
    #expect(ios.device == "iPhone 17")
    for invalid in [[:], ["ANDROID_SERIAL": "phone"], ["PROOF_ANDROID_SERIAL": ""],
                    ["PROOF_ANDROID_SERIAL": "emulator-5554", "ANDROID_SERIAL": "phone"]] {
        #expect(throws: ReviewFailure.self) { try MobileChecks(["android"], environment: invalid) }
    }
    for args in [["--review"], ["ios", "--edit-only"], ["ios", "ios"], ["foo"], ["--apk", "--commit", "other"]] {
        #expect(throws: ReviewFailure.self) { try MobileChecks(args, environment: env) }
    }
}

@Test func hardwareIsRefusedBeforeAnyMutation() {
    var calls = [[String]]()
    let checks = AndroidChecks { args in
        calls.append(args)
        return Data("phone".utf8)
    }
    #expect(throws: ReviewFailure.self) { try checks.exercise(archive: URL(fileURLWithPath: "app.apk"), review: nil) }
    #expect(!calls.isEmpty)
    #expect(calls.allSatisfy { $0.prefix(2) == ["shell", "getprop"] })
}

@Test func mobileReviewTargetsEightIndependentWebProducts() {
    #expect(AndroidChecks.products.map(\.0) == [
        "2048", "LivingTypography", "HackerNews", "MemeCreator", "Pokedex", "DatePlanner", "MapExplorer", "Slalom",
    ])
    #expect(AndroidChecks.products.allSatisfy { !$0.1.isEmpty && $0.1 != $0.0 })
}

/// The test doubles only the device transport. The same XML parser,
/// pixel check, keyboard commands and persistence assertion run here.
private final class MobileFixture {
    var lostEdit = false
    var marker = ""
    var launches = 0
    var commands = [[String]]()

    func send(_ args: [String]) throws -> Data {
        commands.append(args)
        if args == ["exec-out", "screencap"] {
            var pixels = Data([64, 0, 0, 0, 64, 0, 0, 0, 1, 0, 0, 0])
            pixels.append(Data(repeating: 255, count: 64 * 64 * 4))
            for row in [5, 14, 24] {
                for offset in 0..<96 { pixels[12 + row * 64 * 4 + offset] = 0 }
                for x in stride(from: 32, through: 52, by: 4) {
                    for channel in 0..<3 { pixels[12 + (row * 64 + x) * 4 + channel] = 0 }
                }
            }
            return pixels
        }
        if args == ["logcat", "-d"] {
            return Data()
        }
        guard args.first == "shell" else { return Data() }
        if args.prefix(3) == ["shell", "pm", "clear"] { return Data("Success\n".utf8) }
        if args[1] == "getprop" {
            return Data((args.last == "ro.kernel.qemu" ? "1" : "emulator").utf8)
        }
        if args.prefix(3) == ["shell", "am", "start"] {
            launches += 1
            if lostEdit { marker = "" }
        }
        if args.prefix(3) == ["shell", "input", "text"], args[3].hasPrefix("//Shaker") { marker = args[3] }
        guard args[1] == "cat" else { return Data() }
        var values = ["Examples", "Falling Vase", "2048", "Game2048App&#10;" + marker, "Project Options",
                      "Open Examples", "Choose Product", "Run Product", "Run on the web", "Done",
                      "New Project…", "Create", "Hello, world!", "App, Library and Command Line Tool",
                      "Text(Greeting.message)", "ProjectLibrary", "Build Product", "Built ProjectLibrary for WASI",
                      "MyCLI", "Waiting for input", "Standard input", "Send", "Hello, Ada!", "Exited with code 0",
                      "MyApp", "Hello"]
        values += AndroidChecks.products.flatMap { [$0.0, $0.1] }
        let xml = values.map { value in
            """
            <node enabled="true" package="com.LoganShire.Shaker" class="android.widget.EditText"
                  bounds="[0,0][64,64]" text="\(value)" />
            """
        }.joined()
        return Data("""
            <hierarchy><node package="com.LoganShire.Shaker" class="android.webkit.WebView"
              bounds="[0,0][64,64]" enabled="true">\(xml)</node></hierarchy>
            """.utf8)
    }
}

@Test func accessibleWebTextNeedsVisiblePixelsInsideItsOwnWebView() throws {
    let fixture = MobileFixture()
    let xml = Data("""
        <hierarchy>
          <node package="shaker" text="Outside" bounds="[10,4][58,40]" enabled="true" />
          <node package="shaker" class="android.webkit.WebView" bounds="[8,4][60,58]" enabled="true">
            <node package="shaker" text="Clipped" bounds="[0,0][58,40]" enabled="true" />
            <node package="shaker" text="Inside" bounds="[10,4][58,40]" enabled="true" />
            <node package="shaker" text="Blank" bounds="[10,41][58,51]" enabled="true" />
          </node>
          <node package="shaker" text="Toolbar" bounds="[10,4][58,40]" enabled="true" />
        </hierarchy>
        """.utf8)
    let display = AndroidDisplay(package: "shaker") { args in args.first == "cat" ? xml : Data() }
    var pixels = try fixture.send(["exec-out", "screencap"])
    try display.checkWebContent("Inside", seconds: 0) { pixels }
    for label in ["Outside", "Clipped", "Blank", "Toolbar"] {
        #expect(throws: AndroidReviewFailure.self) { try display.checkWebContent(label, seconds: 0) { pixels } }
    }
    pixels.resetBytes(in: 12..<pixels.count)
    #expect(throws: AndroidReviewFailure.self) { try display.checkWebContent("Inside", seconds: 0) { pixels } }
    #expect(throws: AndroidReviewFailure.self) { try display.checkWebContent("Inside", seconds: 0) { pixels.dropLast() } }
}

@Test func confirmsEditedSourceAndRejectsAnUnchangedReinstall() throws {
    let fixture = MobileFixture()
    let checks = AndroidChecks(command: fixture.send, pause: { _ in })
    try checks.exercise(archive: URL(fileURLWithPath: "app.apk"), review: nil, editOnly: true)
    #expect(fixture.launches == 2)
    #expect(fixture.commands.contains(["shell", "pm", "clear", ReviewFiles.bundle]))
    #expect(fixture.marker.hasPrefix("//Shaker"))
    #expect(!fixture.commands.joined().contains(where: { ["root", "su", "exec-in", "run-as"].contains($0) }))
    fixture.lostEdit = true
    #expect(throws: ReviewFailure.self) { try checks.editAndReopen() }
}

@Test func exercisesTheCompleteMobileSequenceWithOnlyTheTestTransport() throws {
    let fixture = MobileFixture()
    let checks = AndroidChecks(command: fixture.send, pause: { _ in })
    try checks.exercise(archive: URL(fileURLWithPath: "app.apk"), review: nil)
    #expect(fixture.launches == 12)
    #expect(fixture.commands.contains(["shell", "input", "text", "Ada"]))
    let swipes = fixture.commands.filter { $0.prefix(3) == ["shell", "input", "swipe"] }
    #expect(swipes.count == 1)
    // Eight browsers, local 2048, two new packages and the edited package.
    #expect(fixture.commands.filter { $0 == ["logcat", "-c"] }.count == 12)
}
