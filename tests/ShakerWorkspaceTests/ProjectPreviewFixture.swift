/// Both files include a named preview. The companion is required in both
/// directions so dropping either staged file is a compile error.
enum ProjectPreviewFixture {
    static let entry = """
    import SwiftUI

    enum Greeting {
        static let note = "A note from the companion view"
        static func divide(_ values: [Int]) -> Int { values.reduce(1, /) }
    }

    @main struct GreetingApp: App {
        var body: some Scene { WindowGroup { GreetingCard(message: "Morning in the app") } }
    }

    #Preview("Morning") {
        GreetingCard(message: "Morning in the preview")
    }
    """

    static let companion = """
    import SwiftUI

    struct GreetingCard: View {
        let message: String
        @State private var opened = false

        var body: some View {
            VStack {
                Text(message)
                if opened { Text(Greeting.note) }
                Button("Open note") { opened = true }
            }
        }
    }

    #Preview("Evening") {
        GreetingCard(message: "Evening in the preview")
    }
    """
}
