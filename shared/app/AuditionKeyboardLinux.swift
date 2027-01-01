#if canImport(ShakerMedia) && os(Linux)
import Dispatch

/// Isomer's Linux renderer forwards KeyPress to focused text fields only.
/// Listen while the audio panel owns the window. Observe just its controls,
/// leave SDL's event filter alone and detach on exit. No SDL pointer crosses
/// threads, even if a window closes with a key event still queued.
@MainActor final class AuditionKeyboard {
    private typealias Watch = @convention(c) (UnsafeRawPointer?, UnsafeRawPointer?) -> Int32
    private typealias Register = @convention(c) (Watch, UnsafeRawPointer) -> Void
    private static weak var active: AuditionKeyboard?
    private static var next = 0

    private var token = 0
    var focus = AuditionKeyboardFocus()
    private var focusedWindow: (() -> UInt32?)?
    private var receive: ((String, Bool, Bool) -> Bool)?
    private final class Registration {
        let remove: Register
        let id: Int

        init(add: Register, remove: Register, id: Int) {
            self.remove = remove
            self.id = id
            if let data = UnsafeRawPointer(bitPattern: id) { add(AuditionKeyboard.relay, data) }
        }

        deinit {
            if let data = UnsafeRawPointer(bitPattern: id) { remove(AuditionKeyboard.relay, data) }
        }
    }
    private var registration: Registration?

    func start(_ receive: @escaping (String, Bool, Bool) -> Bool) {
        Self.active?.stop()
        guard let add = try? auditionSDL("SDL_AddEventWatch", as: Register.self),
              let remove = try? auditionSDL("SDL_DelEventWatch", as: Register.self),
              let focused = try? auditionSDL("SDL_GetKeyboardFocus", as: (@convention(c) () -> OpaquePointer?).self),
              let identify = try? auditionSDL("SDL_GetWindowID", as: (@convention(c) (OpaquePointer) -> UInt32).self)
        else { return }
        Self.next += 1
        token = Self.next
        self.receive = receive
        focusedWindow = { focused().map(identify) }
        focus.window = focusedWindow?() ?? 0
        Self.active = self
        registration = Registration(add: add, remove: remove, id: token)
    }

    func stop() {
        registration = nil
        token = 0
        focusedWindow = nil
        receive = nil
        if Self.active === self { Self.active = nil }
    }

    private nonisolated static let relay: Watch = { data, raw in
        guard let data, let raw, let event = AuditionKeyboardEvent(raw) else { return 1 }
        let id = Int(bitPattern: data)
        DispatchQueue.main.async {
            guard let owner = active, owner.token == id,
                  let (code, down, shift) = owner.focus.receive(event, focused: owner.focusedWindow?())
            else { return }
            _ = owner.receive?(code, down, shift)
        }
        return 1
    }
}
#endif
