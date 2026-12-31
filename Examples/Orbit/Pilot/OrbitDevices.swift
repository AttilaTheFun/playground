#if os(macOS)
import AppKit

/// A real first responder confines game keys to the viewport. SwiftUI
/// continues to hit-test the buttons and drag gestures above this view.
@MainActor final class OrbitInputView: NSView {
    weak var controls: OrbitControls?
    var embedded = false
    override var acceptsFirstResponder: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    var active: Bool {
        guard let window, NSApp.isActive, window.isKeyWindow,
              NSApp.modalWindow == nil, window.attachedSheet == nil,
              !isHiddenOrHasHiddenAncestor, !visibleRect.isEmpty else { return false }
        return true
    }

    var focused: Bool { active && window?.firstResponder === self }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else {
            controls?.loseFocus()
            return
        }
        if embedded {
            guard let devices = controls?.devices, devices.initialFocusRequested else { return }
            // Consume even if another control already has focus. Reattaching
            // the viewport or opening the inspector must never reclaim it.
            devices.initialFocusRequested = false
            let responder = window.firstResponder
            guard window.attachedSheet == nil,
                  responder == nil || responder === window || responder === window.contentView else { return }
        }
        window.makeFirstResponder(self)
    }

    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        controls?.loseFocus()
        return true
    }

    private func keyCode(_ event: NSEvent) -> String? {
        if controls?.inTheater == true {
            if event.keyCode == 37 { return "KeyL" }
            if event.keyCode == 38 { return "KeyJ" }
        }
        return OrbitDevices.keyCodes[event.keyCode]
    }

    override func keyDown(with event: NSEvent) {
        guard focused, event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
              let code = keyCode(event) else {
            super.keyDown(with: event)
            return
        }
        if !event.isARepeat { controls?.key(code, down: true) }
    }

    override func keyUp(with event: NSEvent) {
        guard focused, let code = keyCode(event) else {
            super.keyUp(with: event)
            return
        }
        controls?.key(code, down: false)
    }

    func mouse(_ event: NSEvent) -> NSEvent? {
        guard active, let window, event.window === window else { return event }
        let inside = visibleRect.contains(convert(event.locationInWindow, from: nil))
        if event.type == .leftMouseDown {
            if inside && !event.modifierFlags.contains(.control) {
                window.makeFirstResponder(self)
            } else if focused {
                window.makeFirstResponder(nil)
            }
            return event
        }
        guard focused else { return event }
        if event.type == .rightMouseUp {
            controls?.key("MouseRight", down: false)
            return event
        }
        guard inside, event.modifierFlags.intersection([.command, .control, .option]).isEmpty
        else { return event }
        controls?.key("MouseRight", down: true)
        return nil
    }
}
#endif
#if canImport(GameController)
import GameController
#endif

/// Native adapters translate to the same raw inputs as the web host.
/// Only listen while the game view is active.
@MainActor final class OrbitDevices {
    func activate(_ controls: OrbitControls) {
        #if os(macOS)
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .rightMouseUp]) {
            [weak self] event in
            guard let region = self?.region else { return event }
            return region.mouse(event)
        }
        lossOfFocus = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: nil, queue: .main
        ) { [weak self, weak controls] _ in
            MainActor.assumeIsolated {
                if self?.focused != true { controls?.loseFocus() }
            }
        }
        #endif
    }

    func deactivate() {
        #if os(macOS)
        if let monitor { NSEvent.removeMonitor(monitor) }
        if let lossOfFocus { NotificationCenter.default.removeObserver(lossOfFocus) }
        if focused { region?.window?.makeFirstResponder(nil) }
        wasFocused = false
        monitor = nil
        lossOfFocus = nil
        #endif
    }

    func poll(_ controls: OrbitControls) {
        #if os(macOS)
        // A system panel can suspend input without the viewport resigning
        // first responder. Its key-up events belong to the panel.
        let accepting = focused
        if wasFocused && !accepting { controls.loseFocus() }
        wasFocused = accepting
        guard accepting else { return }
        #endif
        #if canImport(GameController)
        guard let pad = (GCController.current ?? GCController.controllers().first)?.extendedGamepad else {
            controls.gamepad(left: .zero, right: .zero, buttons: 0)
            return
        }
        var buttons: UInt32 = 0
        if pad.buttonA.isPressed { buttons |= 1 }
        if pad.buttonB.isPressed { buttons |= 1 << 1 }
        if pad.buttonX.isPressed { buttons |= 1 << 2 }
        if pad.buttonY.isPressed { buttons |= 1 << 3 }
        if pad.rightTrigger.isPressed { buttons |= 1 << 7 }
        if pad.buttonOptions?.isPressed == true { buttons |= 1 << 8 }
        if pad.buttonMenu.isPressed { buttons |= 1 << 9 }
        if pad.dpad.up.isPressed { buttons |= 1 << 12 }
        if pad.dpad.down.isPressed { buttons |= 1 << 13 }
        if pad.dpad.left.isPressed { buttons |= 1 << 14 }
        if pad.dpad.right.isPressed { buttons |= 1 << 15 }
        controls.gamepad(
            left: [pad.leftThumbstick.xAxis.value, -pad.leftThumbstick.yAxis.value],
            right: [pad.rightThumbstick.xAxis.value, -pad.rightThumbstick.yAxis.value],
            buttons: buttons,
            labels: PadButtons(jump: pad.buttonA.localizedName, action: pad.rightTrigger.localizedName,
                               retry: pad.buttonY.localizedName, face: pad.buttonX.localizedName)
        )
        #endif
    }

    #if os(macOS)
    weak var region: OrbitInputView?
    var initialFocusRequested = false
    var focused: Bool { region?.focused == true }
    private var wasFocused = false
    private var monitor: Any?
    private var lossOfFocus: NSObjectProtocol?
    fileprivate static let keyCodes: [UInt16: String] = [
        0: "KeyA", 1: "KeyS", 2: "KeyD", 3: "KeyF", 13: "KeyW", 15: "KeyR", 17: "KeyT",
        18: "Digit1", 19: "Digit2", 20: "Digit3", 21: "Digit4", 35: "KeyP", 36: "Enter",
        49: "Space", 53: "Escape", 123: "ArrowLeft", 124: "ArrowRight", 125: "ArrowDown", 126: "ArrowUp"
    ]
    #endif
}
