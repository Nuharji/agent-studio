import AppKit
import CoreAudio
import PaviCore

/// Spielt Musik direkt ab: sucht den Titel auf YouTube, öffnet ihn und startet die Wiedergabe,
/// falls der Browser automatisches Abspielen blockiert (Safari tut das standardmäßig).
enum MusicPlayer {
    enum PlayError: LocalizedError {
        case notFound, network(String)
        var errorDescription: String? {
            switch self {
            case .notFound: "Kein passendes Video gefunden."
            case .network(let m): "YouTube nicht erreichbar: \(m)"
            }
        }
    }

    /// Sucht und öffnet; `completion` (Main-Thread) mit dem gefundenen Titel.
    static func play(_ query: String, service: MusicService, completion: @escaping (Result<String, Error>) -> Void) {
        var comps = URLComponents(string: "https://www.youtube.com/results")!
        comps.queryItems = [URLQueryItem(name: "search_query", value: query)]
        var req = URLRequest(url: comps.url!, timeoutInterval: 8)
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15",
                     forHTTPHeaderField: "User-Agent")
        req.setValue("de-DE,de;q=0.9", forHTTPHeaderField: "Accept-Language")
        // Nur notwendige Cookies: „SOCS=CAI“ = Cookie-Abfrage abgelehnt (sonst leitet YouTube in der EU auf die Zustimmungsseite um).
        req.setValue("SOCS=CAI", forHTTPHeaderField: "Cookie")
        req.httpShouldHandleCookies = false

        URLSession.shared.dataTask(with: req) { data, _, error in
            let result: Result<String, Error>
            if let error {
                result = .failure(PlayError.network(error.localizedDescription))
            } else if let data, let html = String(data: data, encoding: .utf8), let hit = YouTubeResults.firstHit(in: html) {
                result = .success(hit.title.isEmpty ? query : hit.title)
                DispatchQueue.main.async { open(hit.videoId, service: service) }
            } else {
                result = .failure(PlayError.notFound)
            }
            DispatchQueue.main.async { completion(result) }
        }.resume()
    }

    /// Öffnet die Suchseite (Ausweichlösung, wenn die direkte Suche nicht klappt).
    static func openSearch(_ query: String, service: MusicService) {
        var comps = URLComponents(string: service == .youtubeMusic ? "https://music.youtube.com/search" : "https://www.youtube.com/results")!
        comps.queryItems = [URLQueryItem(name: service == .youtubeMusic ? "q" : "search_query", value: query)]
        if let url = comps.url { NSWorkspace.shared.open(url) }
    }

    private static func open(_ videoId: String, service: MusicService) {
        let base = service == .youtubeMusic ? "https://music.youtube.com/watch?v=" : "https://www.youtube.com/watch?v="
        guard let url = URL(string: base + videoId) else { return }
        let browser = NSWorkspace.shared.urlForApplication(toOpen: url).flatMap { Bundle(url: $0)?.bundleIdentifier }
        NSWorkspace.shared.open(url)
        // Läuft nach dem Laden keine Musik, „drückt“ Pavi Play – wie eine echte Taste, das erlaubt der Browser.
        // Leertaste startet/pausiert bei YouTube Music, „k“ bei YouTube.
        let key: CGKeyCode = service == .youtubeMusic ? 49 : 40
        PlayWatcher(browser: browser, key: key).start()
    }
}

/// Sorgt nach dem Öffnen dafür, dass wirklich Musik läuft.
/// Weg 1 (zuverlässig): den Play/Pause-Knopf der Seite über die Bedienungshilfen lesen und drücken.
/// Weg 2 (falls der Browser keinen Knopf zeigt): bei Stille die Wiedergabe-Taste der Seite tippen.
final class PlayWatcher {
    let browser: String?
    let key: CGKeyCode
    static let maxTime = 20.0
    static let maxPresses = 3
    /// Ohne gefundenen Knopf bis hierhin → Tastendruck als Ausweichlösung.
    static let fallbackAfter = 8.0

    private let queue = DispatchQueue(label: "pavi.play-watcher")
    private var started = Date()
    private var pid: pid_t?
    private var presses = 0
    private var lastPress: Date?
    private var playingTicks = 0
    private var keepAlive: PlayWatcher?
    /// Zum Testen: Protokoll der Entscheidungen.
    nonisolated(unsafe) static var log: ((String) -> Void)?

    init(browser: String?, key: CGKeyCode) {
        self.browser = browser
        self.key = key
    }

    func start() {
        keepAlive = self
        started = Date()
        queue.asyncAfter(deadline: .now() + 0.8) { self.tick() }
    }

    private func tick() {
        let elapsed = Date().timeIntervalSince(started)
        if pid == nil, let app = runningBrowser() {
            pid = app.processIdentifier
            BrowserPlayer.enableWebAccessibility(pid: app.processIdentifier)
        }
        let button = pid.flatMap { BrowserPlayer.findButton(pid: $0) }
        Self.log?(String(format: "t=%.1f Knopf=%@ Drücke=%d", elapsed, button.map { "\($0.label)" } ?? "–", presses))

        if let button {
            if button.isPlaying {
                playingTicks += 1
                if playingTicks >= 3 { return finish("läuft") }   // 1,5 s lang „Pause“-Knopf → spielt wirklich
            } else {
                playingTicks = 0
                let cooled = lastPress.map { Date().timeIntervalSince($0) >= 2 } ?? true
                if elapsed >= 1.5 && cooled && presses < Self.maxPresses {
                    let ok = BrowserPlayer.press(button)
                    presses += 1
                    lastPress = Date()
                    Self.log?("→ Play-Knopf gedrückt (\(ok))")
                }
            }
        } else if elapsed >= Self.fallbackAfter {
            DispatchQueue.main.async { self.fallbackKey() }
            return finish("kein Knopf gefunden → Taste")
        }
        if elapsed > Self.maxTime || presses >= Self.maxPresses && lastPress.map({ Date().timeIntervalSince($0) > 4 }) == true {
            return finish("aufgegeben")
        }
        queue.asyncAfter(deadline: .now() + 0.5) { self.tick() }
    }

    private func runningBrowser() -> NSRunningApplication? {
        if let browser { return NSRunningApplication.runningApplications(withBundleIdentifier: browser).first }
        return NSWorkspace.shared.frontmostApplication
    }

    /// Alte Methode: nur bei Stille und nur, wenn der Browser vorne ist (sonst landet die Taste woanders).
    private func fallbackKey() {
        guard !AudioOutput.isPlaying,
              let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier, browser == nil || front == browser
        else { return }
        SystemInput.keyTap(key)
    }

    private func finish(_ why: String) {
        Self.log?("Ende: \(why)")
        if let pid { BrowserPlayer.disableEnhancedAccessibility(pid: pid) }
        keepAlive = nil
    }
}

/// Medientasten (⏯ ⏭ ⏮) – steuern die App, die gerade Musik oder Videos spielt (auch Browser-Tabs).
enum MediaKeys {
    /// - Returns: false bei „Pause“, obwohl nichts läuft.
    @discardableResult
    static func send(_ action: MediaAction) -> Bool {
        let key: Int32
        switch action {
        case .pause:
            // Die Taste schaltet nur um – ohne Prüfung würde „Pause“ bei Stille z. B. die Musik-App starten.
            guard AudioOutput.isPlaying else { return false }
            key = 16                // NX_KEYTYPE_PLAY
        case .resume:
            // Keine Prüfung: Browser halten den Ton nach einer Pause noch ein paar Sekunden „offen“.
            key = 16
        case .next: key = 17        // NX_KEYTYPE_NEXT
        case .previous: key = 18    // NX_KEYTYPE_PREVIOUS
        }
        for down in [true, false] {
            let flags = NSEvent.ModifierFlags(rawValue: down ? 0xa00 : 0xb00)
            let data1 = Int((key << 16) | ((down ? 0xa : 0xb) << 8))
            NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                               context: nil, subtype: 8, data1: data1, data2: -1)?
                .cgEvent?.post(tap: .cghidEventTap)
        }
        return true
    }
}

/// Spielt gerade eine ANDERE App Ton ab? (Pavi selbst zählt nicht – das Mikrofon hält das Ausgabegerät sonst immer „aktiv“.)
enum AudioOutput {
    /// Prozesse, die zu Pavi gehören (z. B. der Sprach-Helfer).
    nonisolated(unsafe) static var ownPIDs: Set<pid_t> = []

    static var isPlaying: Bool {
        guard #available(macOS 14.2, *) else { return false }
        let system = AudioObjectID(kAudioObjectSystemObject)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList,
                                              mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &addr, 0, nil, &size) == noErr, size > 0 else { return false }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &addr, 0, nil, &size, &ids) == noErr else { return false }
        let own = ownPIDs.union([ProcessInfo.processInfo.processIdentifier])
        for id in ids {
            guard let pid = property(id, kAudioProcessPropertyPID, pid_t(0)), !own.contains(pid) else { continue }
            if property(id, kAudioProcessPropertyIsRunningOutput, UInt32(0)) == 1 { return true }
        }
        return false
    }

    private static func property<T>(_ obj: AudioObjectID, _ selector: AudioObjectPropertySelector, _ initial: T) -> T? {
        var addr = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        var value = initial
        var size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(obj, &addr, 0, nil, &size, &value) == noErr ? value : nil
    }
}
