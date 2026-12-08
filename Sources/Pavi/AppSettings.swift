import Foundation
import PaviCore

/// Alle Einstellungen, gespeichert in UserDefaults.
final class AppSettings: ObservableObject {
    static let shared = AppSettings()
    private let d = UserDefaults.standard

    // Gesten
    @Published var gesturesEnabled: Bool { didSet { d.set(gesturesEnabled, forKey: "gesturesEnabled") } }
    @Published var showPreview: Bool { didSet { d.set(showPreview, forKey: "showPreview") } }
    /// Für die Gestenerkennung: Hand nach rechts → Zeiger nach rechts (bei normalen Webcams an).
    @Published var mirrorCamera: Bool { didSet { d.set(mirrorCamera, forKey: "mirrorCamera") } }
    /// Nur Anzeige: Kamerabild wie ein Spiegel zeigen.
    @Published var mirrorPreview: Bool { didSet { d.set(mirrorPreview, forKey: "mirrorPreview") } }
    /// Anteil der Kamerabreite, der der Bildschirmbreite entspricht (kleiner = schnellerer Zeiger).
    @Published var activeArea: Double { didSet { d.set(activeArea, forKey: "activeArea") } }
    /// 1€-Filter minCutoff (kleiner = ruhiger).
    @Published var smoothing: Double { didSet { d.set(smoothing, forKey: "smoothing") } }
    @Published var scrollSpeed: Double { didSet { d.set(scrollSpeed, forKey: "scrollSpeed") } }
    @Published var invertScroll: Bool { didSet { d.set(invertScroll, forKey: "invertScroll") } }
    /// Einzeln ausgeschaltete Gesten (GestureFeature.rawValue).
    @Published var disabledGestures: Set<String> { didSet { d.set(Array(disabledGestures).sorted(), forKey: "disabledGestures") } }

    func isGestureEnabled(_ f: GestureFeature) -> Bool { !disabledGestures.contains(f.rawValue) }
    func setGesture(_ f: GestureFeature, enabled: Bool) {
        if enabled { disabledGestures.remove(f.rawValue) } else { disabledGestures.insert(f.rawValue) }
    }
    /// Pinch-Schwelle (relativ zur Handgröße).
    @Published var pinchThreshold: Double { didSet { d.set(pinchThreshold, forKey: "pinchThreshold") } }
    @Published var showDebug: Bool { didSet { d.set(showDebug, forKey: "showDebug") } }

    // Sprache
    /// So spricht Pavi dich an.
    @Published var userName: String { didSet { d.set(userName, forKey: "userName") } }
    @Published var voiceEnabled: Bool { didSet { d.set(voiceEnabled, forKey: "voiceEnabled") } }
    @Published var extraWakeWords: String { didSet { d.set(extraWakeWords, forKey: "extraWakeWords") } }
    @Published var silenceTimeout: Double { didSet { d.set(silenceTimeout, forKey: "silenceTimeout") } }
    @Published var speechRate: Double { didSet { d.set(speechRate, forKey: "speechRate") } }
    @Published var voiceIdentifier: String { didSet { d.set(voiceIdentifier, forKey: "voiceIdentifier") } }

    // Claude Code
    @Published var claudePath: String { didSet { d.set(claudePath, forKey: "claudePath") } }
    @Published var claudeModel: String { didSet { d.set(claudeModel, forKey: "claudeModel") } }
    @Published var claudeWorkDir: String { didSet { d.set(claudeWorkDir, forKey: "claudeWorkDir") } }
    @Published var claudeAllowedTools: String { didSet { d.set(claudeAllowedTools, forKey: "claudeAllowedTools") } }
    @Published var claudeFullAccess: Bool { didSet { d.set(claudeFullAccess, forKey: "claudeFullAccess") } }

    static let defaultAllowedTools = [
        "Read", "Glob", "Grep", "WebSearch", "WebFetch",
        "Bash(open:*)", "Bash(osascript:*)", "Bash(shortcuts:*)", "Bash(date:*)",
        "Bash(ls:*)", "Bash(mdfind:*)", "Bash(pmset:*)", "Bash(cal:*)",
    ].joined(separator: ",")

    private init() {
        let d = UserDefaults.standard
        func bool(_ k: String, _ def: Bool) -> Bool { d.object(forKey: k) as? Bool ?? def }
        func dbl(_ k: String, _ def: Double) -> Double { d.object(forKey: k) as? Double ?? def }
        func str(_ k: String, _ def: String) -> String { d.string(forKey: k) ?? def }

        gesturesEnabled = bool("gesturesEnabled", true)
        showPreview = bool("showPreview", true)
        mirrorCamera = bool("mirrorCamera", true)
        mirrorPreview = bool("mirrorPreview", false)
        activeArea = dbl("activeArea", 0.45)
        smoothing = dbl("smoothing", 0.8)
        scrollSpeed = dbl("scrollSpeed", 1.6)
        invertScroll = bool("invertScroll", false)
        if let saved = d.stringArray(forKey: "disabledGestures") {
            disabledGestures = Set(saved)
        } else {
            // Übernahme der früheren Einstellung „Wischgesten“.
            disabledGestures = bool("swipesEnabled", true) ? [] : [GestureFeature.spaces.rawValue, GestureFeature.missionControl.rawValue]
        }
        pinchThreshold = dbl("pinchThreshold", 0.30)
        showDebug = bool("showDebug", false)

        voiceEnabled = bool("voiceEnabled", true)
        userName = str("userName", Self.systemFirstName())
        extraWakeWords = str("extraWakeWords", "")
        silenceTimeout = dbl("silenceTimeout", 1.4)
        speechRate = dbl("speechRate", 0.5)
        voiceIdentifier = str("voiceIdentifier", "")

        claudePath = str("claudePath", "")
        claudeModel = str("claudeModel", "sonnet")
        claudeWorkDir = str("claudeWorkDir", NSHomeDirectory())
        claudeAllowedTools = str("claudeAllowedTools", Self.defaultAllowedTools)
        claudeFullAccess = bool("claudeFullAccess", false)
    }

    var gestureConfig: GestureConfig {
        var c = GestureConfig()
        c.activeArea = CGFloat(activeArea)
        c.minCutoff = smoothing
        c.scrollSpeed = scrollSpeed
        c.invertScroll = invertScroll
        c.disabled = Set(disabledGestures.compactMap(GestureFeature.init(rawValue:)))
        c.thresholds.pinchEnter = CGFloat(pinchThreshold)
        c.thresholds.pinchExit = CGFloat(pinchThreshold + 0.12)
        c.screenBounds = SystemInput.screenBounds()
        return c
    }

    /// Vorname aus dem macOS-Benutzerkonto.
    static func systemFirstName() -> String {
        let full = NSFullUserName().trimmingCharacters(in: .whitespaces)
        return full.split(separator: " ").first.map(String.init) ?? NSUserName()
    }

    var trimmedName: String { userName.trimmingCharacters(in: .whitespaces) }

    var wakeWords: [String] {
        extraWakeWords.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}
