import Foundation
import SwiftUI

#if canImport(IsomerMapKit)
import IsomerMapKit

/// SwiftMap draws the tiles and overlays through Isomer's Metal renderer.
struct CityMap: View {
    @Binding var camera: Viewpoint

    private var position: Binding<MapCamera> {
        Binding(get: {
            MapCamera(latitude: camera.latitude, longitude: camera.longitude, zoom: camera.zoom,
                      bearing: camera.bearing, tilt: camera.tilt)
        }, set: {
            camera = Viewpoint(latitude: $0.latitude, longitude: $0.longitude, zoom: $0.zoom,
                               bearing: $0.bearing, tilt: $0.tilt)
        })
    }

    var body: some View {
        Map(camera: position, annotations: Place.landmarks.map {
            MapAnnotation(id: $0.id, latitude: $0.latitude, longitude: $0.longitude, title: $0.id)
        }, polygons: [
            MapPolygon(id: "park", coordinates: Place.park,
                       fillColor: MapColor(red: 0.2, green: 0.78, blue: 0.35, alpha: 0.35)),
        ], polylines: [
            MapPolyline(id: "ferry", coordinates: Place.ferry),
        ])
    }
}
#else
import MapKit

struct CityMap: View {
    @Binding var camera: Viewpoint
    @State private var position: MapCameraPosition = .automatic

    private func coordinates(_ points: [[Double]]) -> [CLLocationCoordinate2D] {
        points.map { CLLocationCoordinate2D(latitude: $0[0], longitude: $0[1]) }
    }

    var body: some View {
        Map(position: $position) {
            ForEach(Place.landmarks) { place in
                Marker(place.id, coordinate: CLLocationCoordinate2D(latitude: place.latitude, longitude: place.longitude))
            }
            MapPolygon(coordinates: coordinates(Place.park)).foregroundStyle(.green.opacity(0.35))
            MapPolyline(coordinates: coordinates(Place.ferry)).stroke(.blue, lineWidth: 4)
        }
        .onChange(of: camera, initial: true) { _, next in
            position = .camera(MapCamera(
                centerCoordinate: CLLocationCoordinate2D(latitude: next.latitude, longitude: next.longitude),
                distance: 65_536_000 / exp2(next.zoom), heading: next.bearing, pitch: next.tilt))
        }
        .onMapCameraChange { context in
            guard position.positionedByUser else { return }
            let current = context.camera
            camera = Viewpoint(latitude: current.centerCoordinate.latitude,
                               longitude: current.centerCoordinate.longitude,
                               zoom: min(19, max(1, log2(65_536_000 / max(1, current.distance)))),
                               bearing: current.heading, tilt: current.pitch)
        }
    }
}
#endif
