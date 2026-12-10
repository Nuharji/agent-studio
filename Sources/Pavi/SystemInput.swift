import AppKit
import Carbon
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
        // Ein Plugin kann für die App vorne eine andere Taste festlegen (z. B. Blender: Zoom = Ziffernblock +/−).
        if let spec = PluginManager.gestureKey(for: action), let combos = KeyCombo.parseSequence(spec) {
            DispatchQueue.main.async { combos.forEach(Self.press) }
            return
        }
        // Pfeiltasten tragen auf echten Tastaturen die Flags „Fn“ und „Ziffernblock“.
        let arrow: CGEventFlags = [.maskControl, .maskSecondaryFn, .maskNumericPad]
        switch action {
        case .spaceLeft: Self.keyTap(123, flags: arrow)
        case .spaceRight: Self.keyTap(124, flags: arrow)
        case .missionControl: Self.keyTap(126, flags: arrow)
        // Tastaturbelegung nur auf dem Main-Thread abfragen (Text-Input-Services verlangen das).
        case .zoomIn: DispatchQueue.main.async { Self.commandKey("+", fallback: 24) }
        case .zoomOut: DispatchQueue.main.async { Self.commandKey("-", fallback: 27) }
        }
    }

    func activateVoice() {
        onVoice?()
    }

    // MARK: - Tastatur

    /// ⌘ + Zeichen, unabhängig von der Tastaturbelegung (auf Deutsch liegt „+“ woanders als auf US).
    static func commandKey(_ character: String, fallback: CGKeyCode) {
        let (code, shift) = keyCode(for: character) ?? (fallback, false)
        var flags: CGEventFlags = .maskCommand
        if shift { flags.insert(.maskShift) }
        keyTap(code, flags: flags)
    }

    private static var keyCache: [String: (CGKeyCode, Bool)] = [:]
    private static var cachedLayoutID: String?

    /// Sucht die Taste, die in der aktuellen Belegung dieses Zeichen erzeugt (ohne oder mit Umschalt). Nur Main-Thread.
    static func keyCode(for character: String) -> (CGKeyCode, Bool)? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let dataPtr = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let layoutID = TISGetInputSourceProperty(source, kTISPropertyInputSourceID)
            .map { Unmanaged<CFString>.fromOpaque($0).takeUnretainedValue() as String }
        if layoutID != cachedLayoutID { keyCache = [:]; cachedLayoutID = layoutID }
        if let hit = keyCache[character] { return hit }

        let data = Unmanaged<CFData>.fromOpaque(dataPtr).takeUnretainedValue() as Data
        let result: (CGKeyCode, Bool)? = data.withUnsafeBytes { raw in
            guard let layout = raw.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return nil }
            for shift in [false, true] {
                let mods: UInt32 = shift ? UInt32(shiftKey >> 8) & 0xFF : 0
                for code in 0..<128 {
                    var dead: UInt32 = 0
                    var length = 0
                    var chars = [UniChar](repeating: 0, count: 4)
                    let status = UCKeyTranslate(layout, UInt16(code), UInt16(kUCKeyActionDown), mods, UInt32(LMGetKbdType()),
                                                OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, 4, &length, &chars)
                    if status == noErr, length > 0, String(utf16CodeUnits: chars, count: length) == character {
                        return (CGKeyCode(code), shift)
                    }
                }
            }
            return nil
        }
        keyCache[character] = result
        return result
    }

    /// Tastenkürzel aus einem Plugin drücken. Zeichen werden in der aktuellen Belegung gesucht – nur Main-Thread.
    static func press(_ combo: KeyCombo) {
        var flags: CGEventFlags = []
        for m in combo.modifiers {
            switch m {
            case .command: flags.insert(.maskCommand)
            case .shift: flags.insert(.maskShift)
            case .option: flags.insert(.maskAlternate)
            case .control: flags.insert(.maskControl)
            case .function: flags.insert(.maskSecondaryFn)
            }
        }
        switch combo.key {
        case .code(let code, let numericPad):
            if numericPad { flags.insert(.maskNumericPad) }
            if (122...126).contains(code) || [96, 97, 98, 99, 100, 101, 103, 109, 111, 115, 116, 117, 118, 119, 120, 121].contains(code) {
                flags.insert(.maskSecondaryFn)   // F-Tasten, Pfeile, Pos1/Ende wie von einer echten Tastatur
            }
            keyTap(CGKeyCode(code), flags: flags)
        case .character(let ch):
            guard let (code, shift) = keyCode(for: ch) else { return }
            if shift { flags.insert(.maskShift) }
            keyTap(code, flags: flags)
        }
    }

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
