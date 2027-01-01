import Foundation
import SwiftUI

struct Place: Identifiable {
    let id: String
    let latitude: Double
    let longitude: Double

    static let landmarks = [
        Place(id: "Ferry Building", latitude: 37.7955, longitude: -122.3937),
        Place(id: "Golden Gate Bridge", latitude: 37.8199, longitude: -122.4783),
        Place(id: "Alcatraz Island", latitude: 37.8270, longitude: -122.4230),
    ]
    static let park = [
        [37.7714, -122.5110], [37.7748, -122.4553],
        [37.7680, -122.4547], [37.7645, -122.5104],
    ]
    static let ferry = [
        [37.7955, -122.3937], [37.8080, -122.4090],
        [37.8210, -122.4180], [37.8270, -122.4230],
    ]
}

struct Viewpoint: Equatable {
    var latitude = 37.7955
    var longitude = -122.4400
    var zoom = 11.5
    var bearing = 0.0
    var tilt = 0.0

    /// A screen-space nudge, rotated into Web Mercator tile coordinates.
    mutating func pan(east: Double, north: Double) {
        let direction = bearing * .pi / 180
        let step = 120 / (256 * exp2(zoom))
        let x = step * (east * cos(direction) + north * sin(direction))
        let y = step * (north * cos(direction) - east * sin(direction))
        longitude = (longitude + 540 + x * 360).truncatingRemainder(dividingBy: 360) - 180
        let mercator = asinh(tan(latitude * .pi / 180)) + 2 * .pi * y
        latitude = atan(sinh(min(.pi, max(-.pi, mercator)))) * 180 / .pi
    }
}

struct MapExplorerScreen: View {
    @State private var camera = Viewpoint()
    @State private var pan = false

    private var centeredPlace: Place? {
        Place.landmarks.first {
            abs($0.latitude - camera.latitude) < 0.0001 &&
                abs($0.longitude - camera.longitude) < 0.0001
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            CityMap(camera: $camera)
            Divider()
            VStack(spacing: 6) {
                HStack(spacing: 10) {
                    Menu("Places") {
                        ForEach(Place.landmarks) { place in
                            Button(place.id) {
                                camera = Viewpoint(latitude: place.latitude, longitude: place.longitude, zoom: 15)
                            }
                        }
                    }
                    Button("−") { camera.zoom = max(1, camera.zoom - 1) }
                        .buttonStyle(.bordered)
                        .accessibilityLabel("Zoom out")
                    Slider(value: $camera.zoom, in: 1...19) { Text("Zoom") }.labelsHidden()
                    Button("+") { camera.zoom = min(19, camera.zoom + 1) }
                        .buttonStyle(.bordered)
                        .accessibilityLabel("Zoom in")
                    Button("Reset") { camera = Viewpoint() }
                }
                HStack(spacing: 6) {
                    Picker("Camera controls", selection: $pan) {
                        Text("Angle").tag(false)
                        Text("Pan").tag(true)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 132)
                    Spacer(minLength: 0)
                    direction("◀", "left", east: -1)
                    direction("▲", "up", north: 1)
                    direction("▼", "down", north: -1)
                    direction("▶", "right", east: 1)
                }
                .buttonStyle(.bordered)
                if let place = centeredPlace {
                    Text(place.id).font(.subheadline.bold())
                }
            }
            .frame(maxWidth: 520)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
    }

    private func direction(_ symbol: String, _ name: String, east: Double = 0, north: Double = 0) -> some View {
        Button(symbol) {
            if pan {
                camera.pan(east: east, north: north)
            } else {
                camera.bearing += 15 * east
                camera.tilt = min(60, max(0, camera.tilt + 10 * north))
            }
        }
        .accessibilityLabel((pan ? "Pan " : "Tilt / Rotate ") + name)
    }
}
