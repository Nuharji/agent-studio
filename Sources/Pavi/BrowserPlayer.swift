import AppKit
import ApplicationServices
import PaviCore

/// Findet im Browserfenster den Play/Pause-Knopf der Webseite (über die Bedienungshilfen-Schnittstelle).
/// So weiß Pavi zuverlässig, ob wirklich etwas läuft – der Ton allein täuscht: Browser öffnen den Tonkanal
/// beim Laden kurz, auch wenn automatisches Abspielen blockiert ist.
enum BrowserPlayer {
    struct Button {
        let element: AXUIElement
        let label: String
        let isPlaying: Bool   // Knopf zeigt „Pause“ → es läuft
    }

    /// Chromium-Browser zeigen den Inhalt der Webseite erst, wenn eine Bedienungshilfe danach fragt.
    static func enableWebAccessibility(pid: pid_t) {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
    }

    /// „Erweiterte Bedienoberfläche“ wieder aus – sie kann Fensteranimationen verlangsamen.
    static func disableEnhancedAccessibility(pid: pid_t) {
        AXUIElementSetAttributeValue(AXUIElementCreateApplication(pid), "AXEnhancedUserInterface" as CFString, kCFBooleanFalse)
    }

    static func findButton(pid: pid_t, log: ((String) -> Void)? = nil) -> Button? {
        let app = AXUIElementCreateApplication(pid)
        guard let window = attr(app, kAXFocusedWindowAttribute) as! AXUIElement? ?? (attr(app, kAXWindowsAttribute) as? [AXUIElement])?.first
        else { return nil }
        var queue: [AXUIElement] = [window]
        var visited = 0
        while !queue.isEmpty && visited < 6000 {
            let el = queue.removeFirst()
            visited += 1
            if let log, (attr(el, kAXRoleAttribute) as? String) == "AXWebArea" { log("WebArea gefunden") }
            if (attr(el, kAXRoleAttribute) as? String) == kAXButtonRole as String {
                let labels = [kAXDescriptionAttribute, kAXTitleAttribute, kAXHelpAttribute].compactMap { attr(el, $0) as? String }
                if let log, labels.contains(where: { !$0.isEmpty }) { log("Knopf: \(labels)") }
                for l in labels {
                    if let playing = PlayButtonLabel.showsPause(l) { return Button(element: el, label: l, isPlaying: playing) }
                }
            }
            if let children = attr(el, kAXChildrenAttribute) as? [AXUIElement] { queue.append(contentsOf: children) }
        }
        log?("besucht: \(visited), Rest: \(queue.count)")
        return nil
    }

    enum Outcome { case done, alreadyThere, notFound }

    /// Pausiert oder setzt die Wiedergabe im Standardbrowser fort – über den Knopf der Seite, nicht als Umschalt-Taste.
    /// Läuft im Hintergrund; `completion` kommt auf dem Main-Thread.
    static func set(playing want: Bool, completion: @escaping (Outcome) -> Void) {
        let probe = URL(string: "https://music.youtube.com")!
        let id = NSWorkspace.shared.urlForApplication(toOpen: probe).flatMap { Bundle(url: $0)?.bundleIdentifier }
        guard let id, let app = NSRunningApplication.runningApplications(withBundleIdentifier: id).first else {
            completion(.notFound)
            return
        }
        let pid = app.processIdentifier
        DispatchQueue.global(qos: .userInitiated).async {
            enableWebAccessibility(pid: pid)
            defer { disableEnhancedAccessibility(pid: pid) }
            var button: Button?
            // Beim ersten Mal braucht der Browser einen Moment, bis er den Inhalt der Seite zeigt.
            for attempt in 0..<8 {
                button = findButton(pid: pid)
                if button != nil { break }
                if attempt < 7 { Thread.sleep(forTimeInterval: 0.3) }
            }
            let outcome: Outcome
            if let button {
                outcome = button.isPlaying == want ? .alreadyThere : (press(button) ? .done : .notFound)
            } else {
                outcome = .notFound
            }
            DispatchQueue.main.async { completion(outcome) }
        }
    }

    static func press(_ b: Button) -> Bool {
        AXUIElementPerformAction(b.element, kAXPressAction as CFString) == .success
    }

    /// Mittelpunkt des Knopfs in globalen Bildschirmkoordinaten (Ursprung oben links).
    static func center(_ b: Button) -> CGPoint? {
        guard let pv = attr(b.element, kAXPositionAttribute), let sv = attr(b.element, kAXSizeAttribute) else { return nil }
        var p = CGPoint.zero, s = CGSize.zero
        AXValueGetValue(pv as! AXValue, .cgPoint, &p)
        AXValueGetValue(sv as! AXValue, .cgSize, &s)
        guard s.width > 0, s.height > 0 else { return nil }
        return CGPoint(x: p.x + s.width / 2, y: p.y + s.height / 2)
    }

    private static func attr(_ el: AXUIElement, _ name: String) -> AnyObject? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(el, name as CFString, &v) == .success ? v : nil
    }
}
