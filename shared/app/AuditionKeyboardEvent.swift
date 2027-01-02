#if os(Linux) && canImport(ShakerMedia)
import Foundation

/// Copy the small part of an SDL2 event needed on the main thread. The
/// event pointer belongs to SDL and is only valid inside its watch.
struct AuditionKeyboardEvent: Sendable {
    enum Action: Sendable {
        case key(String, down: Bool, shift: Bool)
        case pointer(CGPoint)
        case defocus, blur
    }
    let action: Action
    let window: UInt32

    // SDL2/SDL_events.h and SDL_scancode.h. Use physical key positions,
    // the same layout as KeyboardEvent.code on the web.
    init?(_ raw: UnsafeRawPointer) {
        let type = raw.load(as: UInt32.self)
        switch type {
        case 0x100, 0x101, 0x103, 0x104: // quit or entering background
            window = 0
            action = .blur
            return
        case 0x1101: // output device removed
            guard raw.load(fromByteOffset: 12, as: UInt8.self) == 0 else { return nil }
            window = 0
            action = .blur
            return
        case 0x200: // hidden, minimized, focus lost, closing
            switch raw.load(fromByteOffset: 12, as: UInt8.self) {
            case 2, 7, 13, 14: action = .blur
            default: return nil
            }
        case 0x302, 0x305: action = .defocus // an input method is composing text
        case 0x401:
            action = .pointer(CGPoint(x: Int(raw.load(fromByteOffset: 20, as: Int32.self)),
                                      y: Int(raw.load(fromByteOffset: 24, as: Int32.self))))
        case 0x300, 0x301:
            let modifiers = raw.load(fromByteOffset: 24, as: UInt16.self)
            let scan = raw.load(fromByteOffset: 16, as: Int32.self)
            let down = type == 0x300
            // A key held before a modifier went down still needs its release.
            guard !down || (modifiers & 0x4fc0 == 0 && raw.load(fromByteOffset: 13, as: UInt8.self) == 0)
            else { return nil } // Ctrl, Alt, GUI, Mode or repeat
            if down && scan == 43 { action = .defocus } // Tab
            else {
                guard let code = Self.code(scan) else { return nil }
                action = .key(code, down: down, shift: modifiers & 3 != 0)
            }
        default: return nil
        }
        window = raw.load(fromByteOffset: 8, as: UInt32.self)
    }

    private static func code(_ scan: Int32) -> String? {
        switch scan {
        case 4, 7...11, 13...15, 18, 19, 21...24, 26, 28: "Key" + String(UnicodeScalar(UInt8(scan + 61)))
        case 30...37: "Digit\(scan - 29)"
        case 39: "Digit0"
        case 41: "Escape"
        case 44: "Space"
        case 51: "Semicolon"
        case 52: "Quote"
        case 79: "ArrowRight"
        case 80: "ArrowLeft"
        case 81: "ArrowDown"
        case 82: "ArrowUp"
        default: nil
        }
    }
}

/// The waveform and piano have no text fields. Other controls in the
/// window must keep their own shortcuts after the user moves focus away.
struct AuditionKeyboardFocus {
    var region = CGRect.zero
    var window: UInt32 = 0
    private var engaged = true

    mutating func receive(_ event: AuditionKeyboardEvent, focused: UInt32?) -> (String, Bool, Bool)? {
        guard event.window == 0 || window == 0 || event.window == window else { return nil }
        if window == 0 && event.window == focused { window = event.window }
        switch event.action {
        case .blur: return ("Blur", false, false)
        case .key(let code, let down, let shift):
            guard engaged, !down || event.window == focused else { return nil }
            return (code, down, shift)
        case .pointer(let point) where region.contains(point):
            engaged = true
            return nil
        case .pointer, .defocus:
            guard engaged else { return nil }
            engaged = false
            return ("Defocus", false, false)
        }
    }
}
#endif
