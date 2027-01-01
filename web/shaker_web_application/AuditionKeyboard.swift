#if os(WASI) && canImport(ShakerMedia)
import IsomerFFI

@ExportedEnum
public enum AuditionKeyboardKey: String { case auditionKeyboard }

@ExportedInterface(namespace: "shaker_audio")
public protocol AuditionKeyboardService {
    func listen(id: String, action: @escaping (String, Bool) -> Bool)
    func remove(id: String)
}

@MainActor final class AuditionKeyboard {
    private static var next = 0
    private let id: String
    private let service: (any AuditionKeyboardService)?

    init() {
        Self.next += 1
        id = String(Self.next)
        service = (dependencies[AuditionKeyboardKey.auditionKeyboard] as? () -> any AuditionKeyboardService)?()
            ?? dependencies[AuditionKeyboardKey.auditionKeyboard] as? any AuditionKeyboardService
    }

    func start(_ receive: @escaping @MainActor (String, Bool, Bool) -> Bool) {
        service?.listen(id: id) { key, shift in
            MainActor.assumeIsolated { receive(key, true, shift) }
        }
    }

    func stop() { service?.remove(id: id) }
}
#endif
