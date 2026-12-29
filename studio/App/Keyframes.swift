import Foundation
import ShakerAnimation
import ShakerDocument
import ShakerGeometry
import ShakerScene
import SwiftUI

extension Session {
    var recording: Bool { autoKey && editor.document.animation != nil }
    var keyTimes: [Float] {
        guard cameraLane || path != nil else { return [] }
        return editor.document.animation?.times(for: cameraLane ? nil : path) ?? []
    }

    var sceneKeySummary: String {
        let total = editor.document.animation?.keyCount ?? 0
        return String(total) + (total == 1 ? " scene key" : " scene keys")
    }

    var firstAnimatedPath: String? { editor.document.animation?.tracks.first?.path }

    func showKeys() {
        if let firstAnimatedPath {
            cameraLane = false
            select(firstAnimatedPath)
        } else {
            cameraLane = hasCameraTrack
        }
    }

    func newAnimation() {
        playing = false
        seek(0)
        change(.animate(Clip("Take 1", duration: 4, tracks: [])))
        autoKey = editor.document.animation != nil
        cameraLane = false
        status = "Auto key records transforms and surface edits. Orbit and choose Key camera for a shot."
    }

    func record(_ edits: [Edit], group: String? = nil) {
        playing = false
        attempt {
            try editor.apply(edits, group: group)
            clearSimulation()
            try refresh()
            status = "Updated keys at " + number(elapsed) + " s"
        }
    }

    func recordView() {
        cameraLane = true
        followingCamera = true
        record([.keyCamera(time: elapsed, camera: camera)])
    }

    func deleteAtPlayhead() {
        guard let clip = editor.document.animation else { return }
        if cameraLane {
            record([.keyCamera(time: elapsed, camera: nil)])
            if !hasCameraTrack { followingCamera = false }
        } else if let path {
            let edits: [Edit] = clip.tracks.compactMap { track in
                guard track.path == path, track.keys.contains(where: { $0.time == elapsed }) else { return nil }
                return .key(path: path, target: track.target, time: elapsed, value: nil)
            }
            record(edits)
        }
    }

    func slideTo(_ seconds: Float) {
        guard editor.document.animation != nil else {
            seek(seconds)
            return
        }
        let target = keyTimes.min { abs($0 - seconds) < abs($1 - seconds) }
        let quantized = (seconds * 30).rounded() / 30
        if let target, abs(target - seconds) < duration * 0.007 {
            seek(target)
        } else {
            seek(seconds >= duration ? duration : quantized)
        }
    }
}

struct KeyControls: View {
    let session: Session
    var body: some View {
        let times = session.keyTimes
        let previous = times.last(where: { $0 < session.elapsed })
        let next = times.first(where: { $0 > session.elapsed })
        return HStack(spacing: 6) {
            Action("Auto key", active: session.recording) {
                session.playing = false
                session.autoKey.toggle()
                session.cameraLane = false
            }
            Action("Key camera") { session.recordView() }
            Spacer()
            Action(session.cameraLane ? "Camera" : "Object") { session.cameraLane.toggle() }
            if times.isEmpty && (session.firstAnimatedPath != nil || session.hasCameraTrack) {
                Action("Find keys") { session.showKeys() }
            } else {
                Action("‹") { if let previous { session.seek(previous) } }.disabled(previous == nil)
                Text(String(times.count) + (times.count == 1 ? " key" : " keys")).font(.system(size: 11))
                    .foregroundColor(Ink.muted)
                Action("›") { if let next { session.seek(next) } }.disabled(next == nil)
                Action("Delete key") { session.deleteAtPlayhead() }.disabled(!times.contains(session.elapsed))
            }
        }
    }
}

struct KeyMarkers: View {
    let session: Session
    var body: some View {
        GeometryReader { bounds in
            let times = session.keyTimes
            let stride = max(1, (times.count + 119) / 120)
            ForEach(Array(times.enumerated().compactMap { i, t in i % stride == 0 ? t : nil }), id: \.self) {
                time in
                Rectangle().fill(time == session.elapsed ? Ink.amber : Ink.accent)
                    .frame(width: 6, height: 6).rotationEffect(.degrees(45))
                    .position(x: 8 + CGFloat(time / session.duration) * max(0, bounds.size.width - 16), y: 4)
            }
        }.frame(height: 8)
    }
}
