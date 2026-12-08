import Foundation

// MARK: - Zahlen in Worten

public enum GermanNumber {
    static let ones: [String: Int] = [
        "null": 0, "ein": 1, "eins": 1, "eine": 1, "einen": 1, "einer": 1, "einem": 1, "zwei": 2, "drei": 3, "vier": 4,
        "fünf": 5, "sechs": 6, "sieben": 7, "acht": 8, "neun": 9, "zehn": 10, "elf": 11, "zwölf": 12, "dreizehn": 13,
        "vierzehn": 14, "fünfzehn": 15, "sechzehn": 16, "siebzehn": 17, "achtzehn": 18, "neunzehn": 19,
    ]
    static let tens: [String: Int] = [
        "zwanzig": 20, "dreißig": 30, "vierzig": 40, "fünfzig": 50, "sechzig": 60, "siebzig": 70, "achtzig": 80, "neunzig": 90,
    ]

    /// „10“, „1,5“, „zehn“, „fünfundzwanzig“, „hundert“ → Zahl
    public static func parse(_ word: String) -> Double? {
        let w = word.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".,!?"))
        if let d = Double(w.replacingOccurrences(of: ",", with: ".")) { return d }
        if let v = ones[w] { return Double(v) }
        if let v = tens[w] { return Double(v) }
        if w == "hundert" || w == "einhundert" { return 100 }
        if w == "anderthalb" || w == "eineinhalb" { return 1.5 }
        if w == "zweieinhalb" { return 2.5 }
        // „fünfundzwanzig“
        if let r = w.range(of: "und") {
            let a = String(w[..<r.lowerBound]), b = String(w[r.upperBound...])
            if let x = ones[a], x < 10, let y = tens[b] { return Double(x + y) }
        }
        return nil
    }
}

// MARK: - Timer & Wecker

/// Uhrzeit für einen Wecker. `flexible`: „um 5“ darf auch 17 Uhr heißen, je nachdem, was als Nächstes kommt.
public struct TimeOfDay: Equatable, Sendable {
    public var hour: Int
    public var minute: Int
    public var flexible: Bool

    public init(hour: Int, minute: Int, flexible: Bool = false) {
        self.hour = hour
        self.minute = minute
        self.flexible = flexible
    }

    /// Nächster Zeitpunkt dieser Uhrzeit nach `now`.
    public func nextDate(after now: Date, calendar: Calendar = .current) -> Date {
        func next(_ h: Int) -> Date {
            var c = calendar.dateComponents([.year, .month, .day], from: now)
            c.hour = h; c.minute = minute; c.second = 0
            var d = calendar.date(from: c) ?? now
            if d <= now { d = calendar.date(byAdding: .day, value: 1, to: d) ?? d }
            return d
        }
        let plain = next(hour)
        guard flexible, hour >= 1, hour <= 12 else { return plain }
        return min(plain, next((hour + 12) % 24))
    }
}

public enum TimerParser {
    /// Dauer in Sekunden aus „10 Minuten“, „eine halbe Stunde“, „1 Stunde und 30 Minuten“, „90 Sekunden“ …
    public static func duration(in text: String) -> Int? {
        let lower = text.lowercased()
        var total = 0.0
        var found = false
        // Feste Ausdrücke zuerst
        let fixed: [(String, Double)] = [("dreiviertelstunde", 2700), ("dreiviertel stunde", 2700), ("viertelstunde", 900),
                                         ("viertel stunde", 900), ("halbe stunde", 1800), ("halbe minute", 30)]
        var rest = lower
        for (phrase, secs) in fixed where rest.contains(phrase) {
            total += secs
            found = true
            rest = rest.replacingOccurrences(of: phrase, with: " ")
        }
        let words = rest.split(whereSeparator: { $0 == " " || $0 == "-" }).map(String.init)
        for (i, raw) in words.enumerated() {
            let w = raw.trimmingCharacters(in: CharacterSet(charactersIn: ".,!?"))
            let unit: Double
            if w.hasPrefix("sekunde") || w == "sek" || w == "s" { unit = 1 }
            else if w.hasPrefix("minute") || w == "min" { unit = 60 }
            else if w.hasPrefix("stunde") || w == "std" || w == "h" { unit = 3600 }
            else { continue }
            guard i > 0, var n = GermanNumber.parse(words[i - 1]) else {
                // „Minute“ ohne Zahl davor („eine Minute“ ist abgedeckt, „Minute“ allein = 1)
                if i == 0 || !["und", "halbe"].contains(words[i - 1]) { total += unit; found = true }
                continue
            }
            // „eine und eine halbe Stunde“ ist selten – „1 einhalb“ ignorieren wir.
            if i > 1, words[i - 1] == "halb" || words[i - 1] == "halbe" { n = 0.5 }
            total += n * unit
            found = true
        }
        guard found, total >= 1, total <= 24 * 3600 else { return nil }
        return Int(total.rounded())
    }

    /// „um 7 Uhr“, „um 7 Uhr 30“, „um 7:30“, „um halb acht“, „um sieben“
    public static func timeOfDay(in text: String, flexible: Bool) -> TimeOfDay? {
        let lower = text.lowercased()
        guard let r = lower.range(of: "\\bum\\b", options: .regularExpression) else { return nil }
        let words = lower[r.upperBound...].split(separator: " ").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ",!?")) }
        guard let first = words.first else { return nil }
        var hour: Int?
        var minute = 0
        var explicit24 = false
        if first == "halb", words.count > 1, let h = GermanNumber.parse(words[1]) {
            hour = (Int(h) + 23) % 24
            minute = 30
        } else if first.contains(":") || first.contains(".") {
            let parts = first.split(whereSeparator: { $0 == ":" || $0 == "." })
            if parts.count == 2, let h = Int(parts[0]), let m = Int(parts[1]) { hour = h; minute = m }
        } else if let h = GermanNumber.parse(first), h == h.rounded() {
            hour = Int(h)
            if words.count > 2, words[1] == "uhr", let m = GermanNumber.parse(words[2]), m == m.rounded(), m < 60 {
                minute = Int(m)
            }
        }
        guard let h = hour, (0...23).contains(h), (0...59).contains(minute) else { return nil }
        if h > 12 || h == 0 { explicit24 = true }
        return TimeOfDay(hour: h, minute: minute, flexible: flexible && !explicit24)
    }

    static func parse(_ lower: String, original: String) -> LocalCommand? {
        let words = lower.split(separator: " ").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".,!?")) }
        let set = Set(words)
        let mentionsTimer = !set.isDisjoint(with: ["timer", "wecker", "countdown", "stoppuhr"])

        // Status
        if ["wie lange noch", "wie viel zeit noch", "wieviel zeit noch", "wie lange läuft", "wie lange dauert der timer"]
            .contains(where: lower.contains) && words.count <= 8 {
            return .timerStatus
        }
        // Pausieren / Fortsetzen
        if mentionsTimer && words.count <= 6 && duration(in: lower) == nil {
            let haltAn = (set.contains("halte") || set.contains("halt")) && set.contains("an")   // „halte den Timer an“
            if haltAn || !set.isDisjoint(with: ["pausieren", "pausiere", "pausier", "pause", "anhalten", "einfrieren"]) {
                return .timerPause
            }
            if !set.isDisjoint(with: ["weiter", "fortsetzen", "fort", "weiterlaufen", "fortfahren", "weitermachen"]) {
                return .timerResume
            }
        }
        // Abbrechen
        if mentionsTimer && words.count <= 6
            && !set.isDisjoint(with: ["stopp", "stop", "aus", "abbrechen", "löschen", "beenden", "weg", "stoppen", "ausschalten"])
            && duration(in: lower) == nil {
            return .timerCancel
        }

        // „erinnere mich in 10 Minuten an die Wäsche“ / „… um 17 Uhr, dass …“
        for prefix in ["erinnere mich ", "erinner mich "] where lower.hasPrefix(prefix) {
            let rest = String(lower.dropFirst(prefix.count))
            let label = reminderLabel(original: original)
            if rest.hasPrefix("in "), let secs = duration(in: cutAtLabel(rest)) { return .timer(seconds: secs, label: label) }
            if rest.hasPrefix("um "), let t = timeOfDay(in: cutAtLabel(rest), flexible: true) { return .alarm(t, label: label) }
            return nil   // „erinnere mich morgen …“ → Claude (Erinnerungen-App)
        }

        let wake = set.contains("wecker") || lower.contains("weck mich")
        if wake, let t = timeOfDay(in: lower, flexible: false) { return .alarm(t, label: nil) }
        if mentionsTimer || wake, words.count <= 10, let secs = duration(in: lower) { return .timer(seconds: secs, label: nil) }
        return nil
    }

    /// Teil nach „an“ / „dass“ ist der Erinnerungstext – nicht Teil der Zeitangabe.
    private static func cutAtLabel(_ s: String) -> String {
        for sep in [" an ", " dass ", ", dass ", " daran ", " zu "] {
            if let r = s.range(of: sep) { return String(s[..<r.lowerBound]) }
        }
        return s
    }

    private static func reminderLabel(original: String) -> String? {
        let lower = original.lowercased()
        for sep in [" daran, dass ", " daran dass ", ", dass ", " dass ", " an "] {
            if let r = lower.range(of: sep) {
                let offset = lower.distance(from: lower.startIndex, to: r.upperBound)
                let label = String(original.dropFirst(offset)).trimmingCharacters(in: CharacterSet(charactersIn: " .,!?"))
                return label.isEmpty ? nil : label
            }
        }
        return nil
    }
}

public enum TimeFormat {
    /// 600 → „10 Minuten“, 5400 → „1 Stunde und 30 Minuten“, 60 → „eine Minute“
    public static func spoken(_ seconds: Int) -> String {
        let h = seconds / 3600, m = (seconds % 3600) / 60, s = seconds % 60
        func part(_ n: Int, _ one: String, _ many: String) -> String? {
            n == 0 ? nil : (n == 1 ? "eine \(one)" : "\(n) \(many)")
        }
        let parts = [part(h, "Stunde", "Stunden"), part(m, "Minute", "Minuten"), part(s, "Sekunde", "Sekunden")].compactMap { $0 }
        switch parts.count {
        case 0: return "0 Sekunden"
        case 1: return parts[0]
        default: return parts.dropLast().joined(separator: ", ") + " und " + parts.last!
        }
    }

    /// 582 → „9:42“, 3723 → „1:02:03“
    public static func clock(_ seconds: Int) -> String {
        let s = max(0, seconds)
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
    }
}

// MARK: - Gedächtnis

public enum MemoryParser {
    static func parse(_ lowerInput: String, original originalInput: String) -> LocalCommand? {
        // „Merk dir, dass …“: das Komma nach „dir“ stört beim Vergleich der Anfänge.
        let lower = lowerInput.replacingOccurrences(of: "dir, ", with: "dir ")
        let original = originalInput.replacingOccurrences(of: "(?i)dir, ", with: "dir ", options: .regularExpression)
        for prefix in ["bitte merk dir ", "merk dir mal ", "merke dir ", "merk dir ", "merk dir bitte ", "merke dir bitte "]
            where lower.hasPrefix(prefix) {
            var fact = String(original.dropFirst(prefix.count)).trimmingCharacters(in: CharacterSet(charactersIn: " ,.!"))
            for filler in ["bitte ", "mal "] where fact.lowercased().hasPrefix(filler) { fact = String(fact.dropFirst(filler.count)) }
            if fact.lowercased().hasPrefix("dass ") { fact = String(fact.dropFirst(5)) }
            fact = fact.trimmingCharacters(in: CharacterSet(charactersIn: " ,.!"))
            return fact.isEmpty ? nil : .remember(fact)
        }
        if ["vergiss das", "vergiss es", "vergiss das wieder", "vergiss das bitte", "das kannst du vergessen", "lösch das wieder"]
            .contains(lower) {
            return .forget(nil)
        }
        if lower.hasPrefix("vergiss alles") && (lower.contains("über mich") || lower.contains("gemerkt") || lower.contains("gedächtnis"))
            || ["lösch dein gedächtnis", "lösche dein gedächtnis", "gedächtnis löschen"].contains(lower) {
            return .forgetAll
        }
        for prefix in ["vergiss dass ", "vergiss, dass ", "vergiss bitte dass ", "vergiss bitte, dass "] where lower.hasPrefix(prefix) {
            let what = String(original.dropFirst(prefix.count)).trimmingCharacters(in: CharacterSet(charactersIn: " ,.!"))
            return .forget(what.isEmpty ? nil : what)
        }
        return nil
    }

    /// Welche gemerkte Notiz meint „vergiss, dass …“? Die mit den meisten gemeinsamen Wörtern.
    public static func bestMatch(_ query: String, in facts: [String]) -> Int? {
        func words(_ s: String) -> Set<String> {
            Set(WakeWordMatcher.normalize(s).split(separator: " ").map(String.init).filter { $0.count > 2 })
        }
        let q = words(query)
        guard !q.isEmpty else { return nil }
        var best: (Int, Double)?
        for (i, f) in facts.enumerated() {
            let w = words(f)
            guard !w.isEmpty else { continue }
            let score = Double(q.intersection(w).count) / Double(min(q.count, w.count))
            if score >= 0.5, best == nil || score > best!.1 { best = (i, score) }
        }
        return best?.0
    }
}

// MARK: - Routinen

public struct Routine: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    /// Auslösende Sätze, mit Komma getrennt.
    public var triggers: String
    /// Was Claude tun soll.
    public var instructions: String
    public var enabled: Bool

    public init(id: UUID = UUID(), name: String, triggers: String, instructions: String, enabled: Bool = true) {
        self.id = id
        self.name = name
        self.triggers = triggers
        self.instructions = instructions
        self.enabled = enabled
    }

    public var triggerList: [String] {
        (triggers.split(separator: ",").map(String.init) + [name])
            .map(RoutineMatcher.clean).filter { !$0.isEmpty }
    }

    public static let defaults: [Routine] = [
        Routine(name: "Guten Morgen", triggers: "guten morgen, morgen",
                instructions: "Wünsch mir einen guten Morgen. Sag mir kurz das Wetter für heute an meinem Ort, welche Termine ich heute im Kalender habe und welche Erinnerungen heute fällig sind."),
        Routine(name: "Feierabend", triggers: "feierabend, ich mache feierabend, schluss für heute",
                instructions: "Sag mir, welche Termine morgen anstehen, und ob heute noch Erinnerungen offen sind. Wünsch mir dann einen schönen Feierabend."),
    ]
}

public enum RoutineMatcher {
    static func clean(_ s: String) -> String {
        WakeWordMatcher.normalize(s).replacingOccurrences(of: ".", with: "")
    }

    /// „Guten Morgen“, „guten Morgen Pavi“, „starte die Routine Feierabend“ → passende Routine
    public static func match(_ text: String, routines: [Routine]) -> Routine? {
        let t = clean(text)
        let words = t.split(separator: " ")
        for r in routines where r.enabled {
            for trigger in r.triggerList {
                let tw = trigger.split(separator: " ").count
                if t == trigger { return r }
                if t.hasPrefix(trigger + " ") && words.count <= tw + 2 { return r }
                if t.contains("routine") && t.contains(trigger) { return r }
            }
        }
        return nil
    }
}

// MARK: - Rückfragen

public enum FollowUp {
    static let dismissals: Set<String> = [
        "danke", "danke schön", "dankeschön", "vielen dank", "nein danke", "nein", "das wars", "das war's", "das war alles",
        "passt", "passt schon", "gut", "okay", "ok", "okay danke", "ok danke", "super", "super danke", "alles klar", "nichts",
        "nichts mehr", "perfekt", "cool", "cool danke", "top", "danke dir",
    ]

    /// Nach einer Antwort: „Danke“, „Nein, das war’s“ → nichts weiter tun.
    public static func isDismissal(_ text: String) -> Bool {
        let t = WakeWordMatcher.normalize(text).replacingOccurrences(of: ".", with: "")
        return dismissals.contains(t)
    }
}

// MARK: - Verlauf

public struct HistoryEntry: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var date: Date
    public var question: String
    public var answer: String

    public init(id: UUID = UUID(), date: Date = Date(), question: String, answer: String) {
        self.id = id
        self.date = date
        self.question = question
        self.answer = answer
    }
}

// MARK: - Musik

public enum MusicService: String, CaseIterable, Sendable {
    case youtubeMusic, youtube

    public var label: String {
        switch self {
        case .youtubeMusic: "YouTube Music"
        case .youtube: "YouTube"
        }
    }
}

public enum MediaAction: Sendable, Equatable {
    /// Pause nur, wenn etwas läuft; weiter nur, wenn nichts läuft (die Medientaste selbst schaltet nur um).
    case pause, resume, next, previous
}

public enum MusicParser {
    /// Nachsätze, die den Dienst nennen – längere zuerst.
    static let serviceSuffixes: [(String, MusicService)] = [
        ("youtube music", .youtubeMusic), ("youtube musik", .youtubeMusic), ("you tube music", .youtubeMusic),
        ("you tube musik", .youtubeMusic), ("yt music", .youtubeMusic), ("youtubemusic", .youtubeMusic),
        ("youtube", .youtube), ("you tube", .youtube),
    ]
    static let prefixes = ["spiel mir mal ", "spiele mir mal ", "spiel mal ", "spiele mal ", "spiel mir ", "spiele mir ",
                           "spiel bitte ", "spiele bitte ", "spiel ", "spiele ", "play ", "starte das lied ", "starte den song "]
    /// Zu ungenau für eine Suche – dann entscheidet Claude.
    static let vague: Set<String> = ["musik", "etwas", "was", "irgendwas", "irgendetwas", "ein lied", "einen song", "ein spiel",
                                     "weiter", "ab", "etwas musik", "mal was", "meine musik", "musik ab"]

    public static func parse(_ lower: String, original: String) -> LocalCommand? {
        var l = lower
        var o = original
        func drop(prefix n: Int) { l = String(l.dropFirst(n)); o = String(o.dropFirst(n)) }
        func drop(suffix n: Int) { l = String(l.dropLast(n)); o = String(o.dropLast(n)) }

        // Andere Dienste (Spotify, Apple Music) erledigt Claude.
        if ["spotify", "apple music", "musik-app", "musik app", "soundcloud"].contains(where: lower.contains) { return nil }

        var hasVerb = false
        if l.hasSuffix(" ab") { drop(suffix: 3) }
        if l.hasSuffix(" abspielen") { drop(suffix: 10); hasVerb = true }
        if l.hasSuffix(" spielen") { drop(suffix: 8); hasVerb = true }
        var service: MusicService?
        for (name, s) in serviceSuffixes {
            for joiner in [" auf ", " bei ", " in ", " über ", " mit ", " von "] where l.hasSuffix(joiner + name) {
                drop(suffix: (joiner + name).count)
                service = s
                break
            }
            if service != nil { break }
        }
        for p in prefixes where l.hasPrefix(p) {
            drop(prefix: p.count)
            hasVerb = true
            break
        }
        if l.hasSuffix(" ab") { drop(suffix: 3) }
        if l.hasSuffix(" abspielen") { drop(suffix: 10); hasVerb = true }
        if l.hasSuffix(" spielen") { drop(suffix: 8); hasVerb = true }
        // „California Gurls von Katy Perry auf YouTube Music“ geht auch ohne „spiele“.
        guard hasVerb || service != nil else { return nil }
        for filler in ["das lied ", "den song ", "das album ", "den titel ", "die playlist "] where l.hasPrefix(filler) {
            drop(prefix: filler.count)
        }
        let query = o.trimmingCharacters(in: CharacterSet(charactersIn: " ,.!?„“\""))
        let ql = query.lowercased()
        guard !query.isEmpty, !vague.contains(ql), query.split(separator: " ").count <= 12 else { return nil }
        // Fragen („spielen die Bayern heute?“) gehen an Claude.
        if !hasVerb || ["wer ", "wann ", "wie ", "was ", "ob "].contains(where: ql.hasPrefix) {
            guard service != nil else { return nil }
        }
        return .playMusic(query: query, service: service)
    }

    public static func parseMedia(_ lower: String) -> LocalCommand? {
        let t = lower.trimmingCharacters(in: CharacterSet(charactersIn: " .,!?"))
        let pause: Set<String> = ["pause", "musik pausieren", "pausiere die musik", "pausier die musik", "musik pause",
                                  "musik anhalten", "halte die musik an", "musik stoppen", "stopp die musik", "stop die musik",
                                  "mach die musik aus", "musik aus", "lied pausieren", "video pausieren", "pausiere das video",
                                  "video anhalten", "mach mal pause", "pausieren", "pausiere", "pausier", "anhalten",
                                  "wiedergabe pausieren", "wiedergabe anhalten", "pausiere das lied", "lied anhalten"]
        let resume: Set<String> = ["spiel weiter", "spiele weiter", "weiterspielen", "musik weiter", "musik fortsetzen", "play",
                                   "wiedergabe fortsetzen", "video weiter", "mach die musik wieder an", "musik wieder an",
                                   "fortsetzen", "setz fort", "setze fort", "fortfahren", "weiter abspielen", "abspielen",
                                   "wiedergabe starten", "lied fortsetzen", "video fortsetzen", "song fortsetzen",
                                   "spiel das lied weiter", "spiel die musik weiter", "weiter spielen", "fortsetzen bitte", "bitte fortsetzen"]
        let next: Set<String> = ["nächstes lied", "nächster song", "nächster titel", "nächstes", "skip", "überspringen",
                                 "lied überspringen", "song überspringen", "weiter zum nächsten lied", "nächstes video"]
        let previous: Set<String> = ["vorheriges lied", "letztes lied", "voriges lied", "vorheriger song", "vorheriger titel",
                                     "lied zurück", "zurück zum letzten lied", "nochmal von vorne"]
        if pause.contains(t) { return .media(.pause) }
        if resume.contains(t) { return .media(.resume) }
        if next.contains(t) { return .media(.next) }
        if previous.contains(t) { return .media(.previous) }
        return nil
    }
}

/// Erstes passendes Video aus einer YouTube-Ergebnisseite.
public enum YouTubeResults {
    public struct Hit: Equatable, Sendable {
        public var videoId: String
        public var title: String
    }

    public static func firstHit(in html: String) -> Hit? {
        // Normale Treffer stehen in „videoRenderer“ (Werbung nicht).
        guard let re = try? NSRegularExpression(pattern: #""videoRenderer":\{"videoId":"([A-Za-z0-9_-]{11})""#),
              let m = re.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
              let idRange = Range(m.range(at: 1), in: html) else { return nil }
        let id = String(html[idRange])
        var title = ""
        let after = html[idRange.upperBound...].prefix(1500)
        if let t = after.range(of: #""title":\{"runs":\[\{"text":"((?:[^"\\]|\\.)*)""#, options: .regularExpression) {
            let raw = String(after[t])
            if let start = raw.range(of: #""text":""#) {
                title = String(raw[start.upperBound...].dropLast())
                    .replacingOccurrences(of: "\\u0026", with: "&").replacingOccurrences(of: "\\\"", with: "\"")
            }
        }
        return Hit(videoId: id, title: title)
    }
}

/// Beschriftung des Play/Pause-Knopfs einer Webseite (YouTube, YouTube Music …).
public enum PlayButtonLabel {
    static let play: Set<String> = ["wiedergabe", "wiedergeben", "abspielen", "play", "wiedergabe starten"]
    static let pause: Set<String> = ["pause", "pausieren"]

    /// true = Knopf zeigt „Pause“ (es läuft), false = zeigt „Play“, nil = kein Play/Pause-Knopf.
    public static func showsPause(_ label: String) -> Bool? {
        var l = label.trimmingCharacters(in: .whitespaces).lowercased()
        // Tastenkürzel-Hinweis entfernen: „Wiedergabe (k)“ → „wiedergabe“
        if let r = l.range(of: #"\s*\([a-z]\)$"#, options: .regularExpression) { l.removeSubrange(r) }
        if pause.contains(l) { return true }
        if play.contains(l) { return false }
        return nil
    }
}
