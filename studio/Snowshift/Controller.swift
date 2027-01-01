import Foundation
import SwiftUI

struct Controller: View {
    let layout: PadLayout
    let pad: TouchPad
    var body: some View {
        let u = layout.unit
        let left = layout.stick
        return ZStack {
            ZStack {
                Circle().fill(ink.opacity(0.78)).frame(width: 160 * u, height: 160 * u)
                Circle().fill(ice.opacity(0.20)).frame(width: 115 * u, height: 115 * u)
                Text("BOOST").font(.system(size: 11 * u, weight: .heavy)).foregroundColor(
                    pad.boost ? lime : .white
                ).offset(y: -63 * u)
                Text("BRAKE").font(.system(size: 11 * u, weight: .heavy)).foregroundColor(
                    pad.brake ? coral : .white
                ).offset(y: 63 * u)
                Text("‹").font(.system(size: 32 * u, weight: .bold)).foregroundColor(.white).offset(x: -66 * u)
                Text("›").font(.system(size: 32 * u, weight: .bold)).foregroundColor(.white).offset(x: 66 * u)
                ZStack {
                    Circle().fill(pad.steering ? lime : ice).frame(width: 62 * u, height: 62 * u)
                    Circle().fill(ink.opacity(0.15)).frame(width: 48 * u, height: 48 * u)
                    Circle().fill(ink).frame(width: 12 * u, height: 12 * u)
                }.offset(x: pad.axis.x * 49 * u, y: pad.axis.y * 49 * u)
            }.offset(x: left.x - layout.width / 2, y: left.y - layout.height / 2)
            face(.jump)
            face(.spin)
            face(.grab)
            face(.backflip)
        }.frame(width: layout.width, height: layout.height).allowsHitTesting(false)
    }

    func face(_ b: PadLayout.Button) -> some View {
        let p = layout.center(b)
        let pressed = pad.button == b
        let size = layout.unit * b.size
        let color = b == .jump ? lime : b == .backflip ? ice : ink
        let title = b.title
        return ZStack {
            Circle().fill(ink.opacity(0.32)).frame(width: size + 5, height: size + 5).offset(y: 3)
            Circle().fill(pressed ? coral : color).frame(width: size, height: size)
            Text(title).font(
                .system(
                    size: (b == .jump ? 17 : title.count > 7 ? 10 : title.count > 5 ? 11 : 14) * layout.unit,
                    weight: .heavy)
            )
            .foregroundColor(pressed || b == .jump || b == .backflip ? ink : .white)
            .lineLimit(1)
        }.offset(x: p.x - layout.width / 2, y: p.y - layout.height / 2 + (pressed ? 3 : 0))
    }
}
