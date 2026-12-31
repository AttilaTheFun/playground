import Foundation
import ShakerWorld

/// One flag byte per control change. Bits 0...2 select new little-endian
/// Float bits for x, y and turn. Bits 3...5 are jump, action and reset.
/// Bit 6 consumes one extra input. Bit 7 inserts a positive skipped-tick
/// count (unsigned LEB128, at most three bytes) before the axes.
struct PackedControls: Codable, Sendable {
    private let count: Int
    private let bytes: Data
    private let extras: [FlightInput]

    init(_ events: [Timed<FlightInput, Int>]) throws {
        guard events.count <= FlightArchive.controlLimit else { throw RecordingError.incompatible }
        var stream = [UInt8]()
        var extras = [FlightInput]()
        var previous = FlightInput()
        var tick = 0
        for event in events {
            let input = event.value
            guard event.time >= tick, event.time < FlightArchive.tickLimit,
                  tick > 0 || event.time == 0, input == input.sanitized else { throw RecordingError.incompatible }
            let flags = stream.count
            stream.append(0)
            if input.jump { stream[flags] |= 8 }
            if input.action { stream[flags] |= 16 }
            if input.reset { stream[flags] |= 32 }

            // Keep all other fields in FlightInput's regular Codable form.
            var extra = input
            extra.move = .zero
            extra.turn = 0
            extra.jump = false
            extra.action = false
            extra.reset = false
            if extra != FlightInput() {
                stream[flags] |= 64
                extras.append(extra)
            }
            var skip = event.time - tick
            if skip > 0 { stream[flags] |= 128 }
            while skip > 0 {
                stream.append(UInt8(skip & 127) | (skip >= 128 ? 128 : 0))
                skip >>= 7
            }
            func axis(_ value: Float, _ old: Float, _ bit: UInt8) {
                guard value.bitPattern != old.bitPattern else { return }
                stream[flags] |= bit
                for shift in stride(from: 0, to: 32, by: 8) {
                    stream.append(UInt8(truncatingIfNeeded: value.bitPattern >> shift))
                }
            }
            axis(input.move.x, previous.move.x, 1)
            axis(input.move.y, previous.move.y, 2)
            axis(input.turn, previous.turn, 4)
            previous = input
            tick = event.time + 1
        }
        count = events.count
        bytes = Data(stream)
        self.extras = extras
    }

    init(from decoder: any Decoder) throws {
        do {
            let box = try decoder.container(keyedBy: CodingKeys.self)
            count = try box.decode(Int.self, forKey: .count)
            guard (0...FlightArchive.controlLimit).contains(count) else { throw RecordingError.incompatible }
            bytes = try box.decode(Data.self, forKey: .bytes)
            guard (count...count * 16).contains(bytes.count) else { throw RecordingError.incompatible }
            var list = try box.nestedUnkeyedContainer(forKey: .extras)
            var extras = [FlightInput]()
            while !list.isAtEnd {
                guard extras.count < count else { throw RecordingError.incompatible }
                let extra = try list.decode(FlightInput.self)
                guard extra != FlightInput(), !extra.jump, !extra.action, !extra.reset,
                      extra.move.x.bitPattern == 0, extra.move.y.bitPattern == 0, extra.turn.bitPattern == 0
                else { throw RecordingError.incompatible }
                extras.append(extra)
            }
            self.extras = extras
        } catch { throw RecordingError.incompatible }
    }

    func events(ticks: Int) throws -> [Timed<FlightInput, Int>] {
        guard (count...FlightArchive.tickLimit).contains(ticks), (ticks == 0) == (count == 0)
        else { throw RecordingError.incompatible }
        var stream = bytes.makeIterator()
        func byte() throws -> UInt8 {
            guard let next = stream.next() else { throw RecordingError.incompatible }
            return next
        }
        func axis(_ old: Float) throws -> Float {
            var bits: UInt32 = 0
            for shift in stride(from: 0, to: 32, by: 8) {
                bits |= UInt32(try byte()) << shift
            }
            guard bits != old.bitPattern else { throw RecordingError.incompatible }
            return Float(bitPattern: bits)
        }

        var events = [Timed<FlightInput, Int>]()
        events.reserveCapacity(count)
        var sparse = extras.makeIterator()
        var previous = FlightInput()
        var tick = 0
        for _ in 0..<count {
            let flags = try byte()
            if flags & 128 != 0 {
                guard tick > 0 else { throw RecordingError.incompatible }
                var shift = 0
                while true {
                    let group = try byte()
                    tick += Int(group & 127) << shift
                    if group < 128 {
                        guard group != 0 else { throw RecordingError.incompatible }
                        break
                    }
                    shift += 7
                    guard shift <= 14 else { throw RecordingError.incompatible }
                }
            }
            guard tick < ticks else { throw RecordingError.incompatible }
            var input = FlightInput()
            if flags & 64 != 0 {
                guard let extra = sparse.next() else { throw RecordingError.incompatible }
                input = extra
            }
            input.move.x = flags & 1 != 0 ? try axis(previous.move.x) : previous.move.x
            input.move.y = flags & 2 != 0 ? try axis(previous.move.y) : previous.move.y
            input.turn = flags & 4 != 0 ? try axis(previous.turn) : previous.turn
            input.jump = flags & 8 != 0
            input.action = flags & 16 != 0
            input.reset = flags & 32 != 0
            guard input == input.sanitized else { throw RecordingError.incompatible }
            events.append(Timed(input, at: tick))
            previous = input
            tick += 1
        }
        guard stream.next() == nil, sparse.next() == nil else { throw RecordingError.incompatible }
        return events
    }
}
