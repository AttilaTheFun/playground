import Foundation
import Testing

struct AuditionKeyboardTests {
    /// SDL2 event layout. Simulate just the event watch, without requiring
    /// a display server, audio device or an active desktop session.
    private func event(_ type: UInt32, window: UInt32 = 1, kind: UInt8 = 0,
                       scan: Int32 = 4, modifiers: UInt16 = 0, repeated: Bool = false,
                       x: Int32 = 0, y: Int32 = 0) -> AuditionKeyboardEvent? {
        var words = [UInt64](repeating: 0, count: 7)
        return words.withUnsafeMutableBytes { bytes in
            bytes.storeBytes(of: type, as: UInt32.self)
            bytes.storeBytes(of: window, toByteOffset: 8, as: UInt32.self)
            bytes[12] = kind
            bytes[13] = repeated ? 1 : 0
            bytes.storeBytes(of: scan, toByteOffset: 16, as: Int32.self)
            bytes.storeBytes(of: x, toByteOffset: 20, as: Int32.self)
            bytes.storeBytes(of: y, toByteOffset: 24, as: Int32.self)
            if type != 0x401 { bytes.storeBytes(of: modifiers, toByteOffset: 24, as: UInt16.self) }
            return AuditionKeyboardEvent(bytes.baseAddress!)
        }
    }

    @Test func shortcutsStayInTheFocusedPanel() throws {
        var focus = AuditionKeyboardFocus()
        focus.region = CGRect(x: 50, y: 150, width: 500, height: 300)
        let key = try #require(event(0x300))
        #expect(focus.receive(key, focused: 1)?.0 == "KeyA")
        #expect(focus.receive(key, focused: 2) == nil)
        let other = try #require(event(0x300, window: 2))
        #expect(focus.receive(other, focused: 2) == nil)
        let outside = try #require(event(0x401, x: 100, y: 90))
        let inside = try #require(event(0x401, x: 100, y: 160))
        let tab = try #require(event(0x300, scan: 43))
        let composing = try #require(event(0x302))
        for leave in [outside, tab, composing] {
            #expect(focus.receive(leave, focused: 1)?.0 == "Defocus")
            #expect(focus.receive(key, focused: 1) == nil)
            #expect(focus.receive(inside, focused: 1) == nil)
            #expect(focus.receive(key, focused: 1)?.0 == "KeyA")
        }
    }

    @Test func typingDoesNotStartVoicesOrSwallowARelease() throws {
        for modifiers: UInt16 in [0x40, 0x100, 0x400, 0x4000] {
            #expect(event(0x300, modifiers: modifiers) == nil)
            var focus = AuditionKeyboardFocus()
            let up = try #require(event(0x301, modifiers: modifiers))
            #expect(focus.receive(up, focused: nil)?.1 == false)
        }
        for scan: Int32 in [4, 21, 44, 79, 80] {
            #expect(event(0x300, scan: scan, repeated: true) == nil)
        }
        var focus = AuditionKeyboardFocus()
        let arrow = try #require(event(0x300, scan: 80, modifiers: 1))
        let shortcut = focus.receive(arrow, focused: 1)
        let (code, down, shift) = try #require(shortcut)
        #expect(code == "ArrowLeft" && down && shift)
    }

    @Test func audioLossOrBackgroundingReleasesThePlayer() throws {
        var focus = AuditionKeyboardFocus()
        focus.window = 1
        for kind: UInt8 in [2, 7, 13, 14] {
            let loss = try #require(event(0x200, kind: kind))
            #expect(focus.receive(loss, focused: nil)?.0 == "Blur")
        }
        let other = try #require(event(0x200, window: 2, kind: 13))
        #expect(focus.receive(other, focused: 1) == nil)
        for type: UInt32 in [0x100, 0x101, 0x103, 0x104, 0x1101] {
            let loss = try #require(event(type, window: 7))
            #expect(focus.receive(loss, focused: nil)?.0 == "Blur")
        }
        #expect(event(0x1101, kind: 1) == nil) // microphone unplugged
    }
}
