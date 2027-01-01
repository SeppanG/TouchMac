// Generazione di eventi macOS (mouse, scorrimento, zoom, tasti) con CGEvent.

import Cocoa

enum Synth {
    static let src = CGEventSource(stateID: .hidSystemState)

    // Campi CGEvent (scorrimento: pubblici; gesto: non documentati, usati anche da WebKit nei test)
    private static let fScrollPhase = CGEventField(rawValue: 99)!
    private static let fMomentumPhase = CGEventField(rawValue: 123)!
    private static let gestureType = CGEventType(rawValue: 29)!        // kCGSEventGesture
    private static let fGestureHIDType = CGEventField(rawValue: 110)!
    private static let fGestureZoom = CGEventField(rawValue: 113)!
    private static let fGesturePhase = CGEventField(rawValue: 132)!
    private static let hidTypeZoom: Int64 = 8                           // kIOHIDEventTypeZoom

    enum Phase: Int64 { case began = 1, changed = 2, ended = 4 }
    enum Momentum: Int64 { case none = 0, began = 1, changed = 2, ended = 3 }

    // MARK: mouse

    static func move(to p: CGPoint) {
        CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: p, mouseButton: .left)?
            .post(tap: .cghidEventTap)
    }

    static func button(_ type: CGEventType, at p: CGPoint, button: CGMouseButton = .left, clicks: Int64 = 1) {
        guard let e = CGEvent(mouseEventSource: src, mouseType: type, mouseCursorPosition: p, mouseButton: button) else { return }
        e.setIntegerValueField(.mouseEventClickState, value: clicks)
        e.post(tap: .cghidEventTap)
    }

    static func click(at p: CGPoint, clicks: Int64) {
        button(.leftMouseDown, at: p, clicks: clicks)
        button(.leftMouseUp, at: p, clicks: clicks)
    }

    static func rightClick(at p: CGPoint) {
        button(.rightMouseDown, at: p, button: .right)
        button(.rightMouseUp, at: p, button: .right)
    }

    // MARK: scorrimento continuo (come un trackpad)

    static func scroll(dx: Double, dy: Double, phase: Phase?, momentum: Momentum = .none) {
        guard let e = CGEvent(scrollWheelEvent2Source: src, units: .pixel, wheelCount: 2,
                              wheel1: Int32(dy.rounded()), wheel2: Int32(dx.rounded()), wheel3: 0) else { return }
        e.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        e.setIntegerValueField(fScrollPhase, value: phase?.rawValue ?? 0)
        e.setIntegerValueField(fMomentumPhase, value: momentum.rawValue)
        e.post(tap: .cghidEventTap)
    }

    // MARK: zoom

    /// Gesto "pinch" nativo (come sul trackpad). delta: variazione relativa, es. 0.05 = +5%.
    static func magnify(_ delta: Double, phase: Phase, at p: CGPoint) {
        guard let e = CGEvent(source: src) else { return }
        e.type = gestureType
        e.location = p
        e.setIntegerValueField(fGestureHIDType, value: hidTypeZoom)
        e.setDoubleValueField(fGestureZoom, value: delta)
        e.setIntegerValueField(fGesturePhase, value: phase.rawValue)
        e.post(tap: .cghidEventTap)
    }

    /// Ripiego: ⌘+ / ⌘−
    static func zoomKey(zoomIn: Bool) {
        type(zoomIn ? "+" : "-", flags: .maskCommand)
    }

    // MARK: tastiera

    static func type(_ s: String, flags: CGEventFlags = []) {
        var chars = Array(s.utf16)
        guard let down = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: true),
              let up = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: false) else { return }
        down.flags = flags
        up.flags = flags
        down.keyboardSetUnicodeString(stringLength: chars.count, unicodeString: &chars)
        up.keyboardSetUnicodeString(stringLength: chars.count, unicodeString: &chars)
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }

    /// Solo pressione o solo rilascio (per i tasti tenuti premuti).
    static func keyEvent(_ code: CGKeyCode, down: Bool, flags: CGEventFlags = []) {
        guard let e = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: down) else { return }
        e.flags = flags
        e.post(tap: .cghidEventTap)
    }

    static func key(_ code: CGKeyCode, flags: CGEventFlags = []) {
        guard let down = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: true),
              let up = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: false) else { return }
        down.flags = flags
        up.flags = flags
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }
}
