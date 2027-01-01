import SwiftUI

@main
struct DatePlannerApp: App {
    var body: some Scene {
        WindowGroup { NavigationStack { DatePlannerScreen() } }
    }
}

#Preview { NavigationStack { DatePlannerScreen() } }
