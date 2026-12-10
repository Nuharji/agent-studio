import Foundation
import PaviCore

/// Alle Einstellungen, gespeichert in UserDefaults.
final class AppSettings: ObservableObject {
    static let shared = AppSettings()
    private let d = UserDefaults.standard

    // Gesten
    @Published var gesturesEnabled: Bool { didSet { d.set(gesturesEnabled, forKey: "gesturesEnabled") } }
    @Published var showPreview: Bool { didSet { d.set(showPreview, forKey: "showPreview") } }
    /// Ganzes HUD sichtbar (⌃⌥ A, „HUD ausblenden“, ✕ im HUD).
    @Published var hudVisible: Bool { didSet { d.set(hudVisible, forKey: "hudVisible") } }
    /// Dynamic Island am Notch (Sprache, Timer, Hinweise).
    @Published var showIsland: Bool { didSet { d.set(showIsland, forKey: "showIsland") } }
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
    /// Website für die ✌️✌️-Geste, z. B. „youtube.com“.
    @Published var website: String { didSet { d.set(website, forKey: "website") } }
    var websiteURL: URL? { WebsiteAddress.url(from: website) }
    /// Ergebnis der Gesten-Kalibrierung (0 = nicht kalibriert, Standardwerte).
    @Published var calibExtended: Double { didSet { d.set(calibExtended, forKey: "calibExtended") } }
    @Published var calibFolded: Double { didSet { d.set(calibFolded, forKey: "calibFolded") } }
    @Published var calibThumbOut: Double { didSet { d.set(calibThumbOut, forKey: "calibThumbOut") } }
    var isCalibrated: Bool { calibExtended > 0 && calibFolded > 0 }

    func applyCalibration(_ t: PoseThresholds) {
        calibExtended = Double(t.extended)
        calibFolded = Double(t.folded)
        calibThumbOut = Double(t.thumbOut)
        pinchThreshold = Double(t.pinchEnter)
    }

    func resetCalibration() {
        calibExtended = 0
        calibFolded = 0
        calibThumbOut = 0
        pinchThreshold = Double(PoseThresholds().pinchEnter)
    }

    // Allgemein
    /// Pavi beim Anmelden automatisch starten.
    @Published var launchAtLogin: Bool { didSet { d.set(launchAtLogin, forKey: "launchAtLogin") } }

    // Sprache
    /// So spricht Pavi dich an.
    @Published var userName: String { didSet { d.set(userName, forKey: "userName") } }
    @Published var voiceEnabled: Bool { didSet { d.set(voiceEnabled, forKey: "voiceEnabled") } }
    /// Eigene Schlüsselwörter, die wie „Pavi“ funktionieren (z. B. „Jarvis“).
    @Published var wakeKeywords: [String] { didSet { d.set(wakeKeywords, forKey: "wakeKeywords") } }
    @Published var wakePavi: Bool { didSet { d.set(wakePavi, forKey: "wakePavi") } }
    @Published var wakeClaude: Bool { didSet { d.set(wakeClaude, forKey: "wakeClaude") } }
    /// Eigene Schlüsselwörter nur mit „Hey“/„Hallo“/„Okay“ davor (weniger Fehlauslöser).
    @Published var keywordsNeedGreeting: Bool { didSet { d.set(keywordsNeedGreeting, forKey: "keywordsNeedGreeting") } }

    var wakeMatcher: WakeWordMatcher {
        WakeWordMatcher(extraPhrases: wakeKeywords, includePavi: wakePavi, includeClaude: wakeClaude,
                        keywordsNeedGreeting: keywordsNeedGreeting)
    }

    func addWakeKeyword(_ raw: String) {
        let k = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k.isEmpty, !wakeKeywords.contains(where: { $0.caseInsensitiveCompare(k) == .orderedSame }) else { return }
        wakeKeywords.append(k)
    }
    @Published var silenceTimeout: Double { didSet { d.set(silenceTimeout, forKey: "silenceTimeout") } }
    @Published var speechRate: Double { didSet { d.set(speechRate, forKey: "speechRate") } }
    @Published var voiceIdentifier: String { didSet { d.set(voiceIdentifier, forKey: "voiceIdentifier") } }
    @Published var speechPitch: Double { didSet { d.set(speechPitch, forKey: "speechPitch") } }
    /// „Spiele …“ ohne Dienst: youtubeMusic, youtube oder "" (Claude entscheidet).
    @Published var musicService: String { didSet { d.set(musicService, forKey: "musicService") } }
    var defaultMusicService: MusicService? { MusicService(rawValue: musicService) }
    /// Nach einer Antwort kurz ohne Weckwort weiter zuhören.
    @Published var followUp: Bool { didSet { d.set(followUp, forKey: "followUp") } }
    @Published var followUpSeconds: Double { didSet { d.set(followUpSeconds, forKey: "followUpSeconds") } }
    /// „Guten Morgen“, „Feierabend“ … → Anweisungen an Claude.
    @Published var routines: [Routine] {
        didSet { d.set(try? JSONEncoder().encode(routines), forKey: "routines") }
    }
    /// Während Pavi spricht/denkt auf „Stopp“ und „Hey Pavi …“ hören.
    @Published var bargeIn: Bool { didSet { d.set(bargeIn, forKey: "bargeIn") } }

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
        hudVisible = bool("hudVisible", true)
        showIsland = bool("showIsland", true)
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
        website = str("website", "")
        calibExtended = dbl("calibExtended", 0)
        calibFolded = dbl("calibFolded", 0)
        calibThumbOut = dbl("calibThumbOut", 0)
        launchAtLogin = bool("launchAtLogin", true)

        voiceEnabled = bool("voiceEnabled", true)
        userName = str("userName", Self.systemFirstName())
        // Übernahme der früheren Komma-Liste „Zusätzliche Weckwörter“.
        wakeKeywords = d.stringArray(forKey: "wakeKeywords")
            ?? str("extraWakeWords", "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        wakePavi = bool("wakePavi", true)
        wakeClaude = bool("wakeClaude", true)
        keywordsNeedGreeting = bool("keywordsNeedGreeting", false)
        silenceTimeout = dbl("silenceTimeout", 1.4)
        speechRate = dbl("speechRate", 0.5)
        voiceIdentifier = str("voiceIdentifier", "")
        speechPitch = dbl("speechPitch", 1.0)
        bargeIn = bool("bargeIn", true)
        followUp = bool("followUp", true)
        musicService = str("musicService", MusicService.youtubeMusic.rawValue)
        followUpSeconds = dbl("followUpSeconds", 5)
        routines = d.data(forKey: "routines").flatMap { try? JSONDecoder().decode([Routine].self, from: $0) } ?? Routine.defaults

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
        if isCalibrated {
            c.thresholds.extended = CGFloat(calibExtended)
            c.thresholds.folded = CGFloat(calibFolded)
            if calibThumbOut > 0 { c.thresholds.thumbOut = CGFloat(calibThumbOut) }
        }
        c.screenBounds = SystemInput.screenBounds()
        return c
    }

    /// Vorname aus dem macOS-Benutzerkonto.
    static func systemFirstName() -> String {
        let full = NSFullUserName().trimmingCharacters(in: .whitespaces)
        return full.split(separator: " ").first.map(String.init) ?? NSUserName()
    }

    var trimmedName: String { userName.trimmingCharacters(in: .whitespaces) }

    /// So ruft man Pavi, z. B. „Hey Pavi“ oder „Hey Jarvis“ (für Ansagen).
    var wakeExample: String {
        if wakePavi { return "Hey Pavi" }
        if let k = wakeKeywords.first { return keywordsNeedGreeting ? "Hey \(k)" : k }
        return wakeClaude ? "Hey Claude" : "Control Option Leertaste"
    }
}
