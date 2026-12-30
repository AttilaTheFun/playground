import Foundation
import Testing

func tick(
    _ r: inout Ride, _ m: Move? = nil, jump: Bool = false, steer: Float = 0, boost: Bool = false,
    brake: Bool = false
) {
    r.tick(steer: steer, jump: jump, brake: brake, charge: boost, trick: m)
}

@Test func snowshiftRun() {
    let values = (0...64).flatMap { i -> [Float] in
        let t = Float(i) / 64
        return [0, 1, 2, 3].map { Backflip(t, $0) }
    }
    let flip = Move.backflip
    #expect(flip.pose(0.5) == [0.5, 0, 0, 1])
    for (i, bad) in [(0, Float.nan), (3, Float.infinity), (4, 1000), (32, 1), (256, 0.95), (7, -0.01)] {
        var broken = values
        broken[i] = bad
        #expect((try? Move.validated("Bad", broken)) == nil)
    }
    var ride = Ride()
    ride.start()
    tick(&ride, flip, jump: true)
    for _ in 0..<35 { tick(&ride) }
    #expect(ride.active?.name == "Backflip" && !ride.grounded)
    let suspended = ride.s
    ride.phase = .paused
    for _ in 0..<50 { tick(&ride) }
    #expect(ride.s == suspended)
    ride.phase = .riding
    for _ in 0..<150 { tick(&ride) }
    #expect(ride.grounded && ride.score >= flip.points && ride.falls == 0)
    for _ in 0..<600 where ride.s < 53 { tick(&ride) }
    #expect(!ride.grounded && ride.y > Hill.base(ride.s) + 2)
    tick(&ride, .spin)
    for _ in 0..<65 { tick(&ride) }
    tick(&ride, .grab)
    for _ in 0..<165 { tick(&ride) }
    #expect(ride.streak == 2 && ride.score >= flip.points + Move.spin.points + 2 * Move.grab.points)
    for _ in 0..<10000 { tick(&ride) }
    #expect(ride.phase == .finished && ride.falls == 0)
    let record = ride.score
    ride.start()
    #expect(ride.best == record && ride.score == 0 && ride.gems == 0)
    tick(&ride, jump: true)
    for _ in 0..<88 { tick(&ride) }
    tick(&ride, flip)
    for _ in 0..<65 { tick(&ride) }
    #expect(ride.falls == 1 && ride.pending == 0)
    ride.start()
    for _ in 0..<150 { tick(&ride, steer: 1, boost: true) }
    #expect(ride.falls == 1)
    for _ in 0..<400 { tick(&ride) }
    #expect(ride.falls == 1 && ride.wipe == 0)
    ride.start()
    for _ in 0..<120 { tick(&ride, boost: true) }
    #expect(ride.speed > 35 && ride.boost < 0.3)
    for _ in 0..<130 { tick(&ride, brake: true) }
    #expect(ride.speed < 20)
    ride.start()
    for i in 0..<12000 where ride.phase == .riding {
        tick(&ride, i % 190 == 0 ? flip : nil, jump: i % 190 == 0)
    }
    #expect(ride.medal == "GOLD")
    func approach() -> Ride {
        var r = Ride()
        r.start()
        r.s = 105.9
        r.x = Hill.railX(1, r.s)
        r.y = Hill.base(r.s)
        tick(&r)
        #expect(r.rail == 1)
        return r
    }
    var onRail = approach()
    for _ in 0..<300 where onRail.s < 131 { tick(&onRail) }
    #expect(onRail.rail == nil && onRail.score >= 360)
    onRail = approach()
    for _ in 0..<150 where onRail.s < 115 { tick(&onRail) }
    tick(&onRail, flip, jump: true)
    #expect(onRail.rail == nil && !onRail.grounded && onRail.combo == 1 && onRail.pending >= 135)
    for _ in 0..<165 { tick(&onRail) }
    #expect(onRail.grounded && onRail.score >= 2 * flip.points && onRail.falls == 0)
}

@Test func twoThumbTricks() {
    for (width, height) in [(320, 568), (390, 844), (844, 390), (1280, 720)] {
        let layout = PadLayout(width: CGFloat(width), height: CGFloat(height))
        var pad = TouchPad()
        let hold = CGPoint(x: layout.stick.x + 35 * layout.unit, y: layout.stick.y - 35 * layout.unit)
        pad.steer(to: hold, in: layout)
        #expect(pad.boost && pad.steer > 0)
        for trick in [PadLayout.Button.spin, .grab, .backflip] {
            let jump = layout.center(.jump)
            let point = layout.center(trick)
            #expect(point.x - (trick.size / 2 + 8) * layout.unit >= layout.divider - 0.01)
            let down = pad.press(jump, in: layout)
            let slide = pad.press(point, in: layout)
            let held = pad.press(point, in: layout)
            #expect(down == "Space")
            #expect(slide == trick.rawValue)
            #expect(held == nil)
            _ = pad.press(nil, in: layout)
            #expect(pad.steering && pad.boost && pad.button == nil)
        }
        pad.steer(to: nil, in: layout)
        #expect(pad == TouchPad())
    }
}
