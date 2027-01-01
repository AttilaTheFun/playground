import ShakerEditor
import SwiftUI

public struct GravityEditor: Editor {
    @Editing var planet: Planet

    public var body: some View {
        VStack(spacing: 12) {
            Text("Gravity")
            Text(String(planet.gravity) + " m/s²")
            Button("Increase gravity") {
                planet.gravity = min(20, planet.gravity + 0.5)
            }
        }.padding()
    }
}
