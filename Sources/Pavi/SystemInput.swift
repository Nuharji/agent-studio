import AppKit
import CoreGraphics
import PaviCore

/// Erzeugt echte Maus- und Tastaturereignisse (braucht die Berechtigung „Bedienungshilfen“).
final class SystemInput: InputSink {
    private let source = CGEventSource(stateID: .hidSystemState)
    /// Wird von der Gesten-Queue aus aufgerufen.
    var onVoice: (() -> Void)?

    var cursorPosition: CGPoint {
        CGEvent(source: nil)?.location ?? .zero
    }

    func moveCursor(to point: CGPoint, dragging: Bool) {
        let type: CGEventType = dragging ? .leftMouseDragged : .mouseMoved
        CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: .left)?
            .post(tap: .cghidEventTap)
    }

    func mouseDown(_ button: MouseButton, at point: CGPoint, clickCount: Int) {
        postMouse(button == .left ? .leftMouseDown : .rightMouseDown, button: button, at: point, clickCount: clickCount)
    }

    func mouseUp(_ button: MouseButton, at point: CGPoint, clickCount: Int) {
        postMouse(button == .left ? .leftMouseUp : .rightMouseUp, button: button, at: point, clickCount: clickCount)
    }

    private func postMouse(_ type: CGEventType, button: MouseButton, at point: CGPoint, clickCount: Int) {
        guard let e = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point,
                              mouseButton: button == .left ? .left : .right) else { return }
        e.setIntegerValueField(.mouseEventClickState, value: Int64(clickCount))
        e.post(tap: .cghidEventTap)
    }

    func scroll(dx: Int32, dy: Int32) {
        CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0)?
            .post(tap: .cghidEventTap)
    }

    func perform(_ action: SystemAction) {
        // Pfeiltasten tragen auf echten Tastaturen die Flags „Fn“ und „Ziffernblock“.
        let arrow: CGEventFlags = [.maskControl, .maskSecondaryFn, .maskNumericPad]
        switch action {
        case .spaceLeft: Self.keyTap(123, flags: arrow)
        case .spaceRight: Self.keyTap(124, flags: arrow)
        case .missionControl: Self.keyTap(126, flags: arrow)
        }
    }

    func activateVoice() {
        onVoice?()
    }

    // MARK: - Tastatur

    static func keyTap(_ code: CGKeyCode, flags: CGEventFlags = []) {
        let src = CGEventSource(stateID: .hidSystemState)
        let down = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: true)
        let up = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: false)
        down?.flags = flags
        up?.flags = flags
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
    }

    /// Tippt beliebigen Unicode-Text (unabhängig vom Tastaturlayout).
    static func type(_ text: String) {
        let src = CGEventSource(stateID: .hidSystemState)
        let units = Array(text.utf16)
        var i = 0
        while i < units.count {
            let chunk = Array(units[i..<min(i + 16, units.count)])
            for keyDown in [true, false] {
                guard let e = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: keyDown) else { continue }
                e.flags = []
                chunk.withUnsafeBufferPointer { e.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: $0.baseAddress) }
                e.post(tap: .cghidEventTap)
            }
            usleep(8000)
            i += 16
        }
    }

    // MARK: - Bildschirme

    /// Umfassendes Rechteck aller aktiven Bildschirme in globalen Koordinaten (Ursprung oben links).
    static func screenBounds() -> CGRect {
        var count: UInt32 = 0
        CGGetActiveDisplayList(0, nil, &count)
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        CGGetActiveDisplayList(count, &ids, &count)
        let rects = ids.prefix(Int(count)).map(CGDisplayBounds)
        guard var union = rects.first else { return CGDisplayBounds(CGMainDisplayID()) }
        for r in rects.dropFirst() { union = union.union(r) }
        return union
    }
}
