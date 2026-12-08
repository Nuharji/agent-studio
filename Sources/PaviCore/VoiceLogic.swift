import Foundation

// MARK: - Weckwort

/// Findet das Weckwort ("Hey Pavi", "Hey Claude", …) in einem laufenden Transkript.
/// Die Spracherkennung schreibt "Claude" auf Deutsch oft als "Cloud", "Klaud" o. ä. – daher die Varianten.
public struct WakeWordMatcher: Sendable {
    public static let defaultGreetings = ["hey", "hei", "hej", "hay", "hi", "he", "ey", "hallo", "ok", "okay", "o.k."]
    public static let paviNames = ["pavi", "pawi", "pavy", "pavie", "pavee", "pa vi", "pa wie", "paffi", "bavi", "bawi"]
    public static let claudeNames = ["claude", "claud", "cloud", "clod", "klod", "klaud", "klaut", "clode", "glod"]
    /// "Pavi" ist kein deutsches Wort; die Erkennung schreibt es z. B. als "Pawi", "Pavy", "Bavi", "Paffi".
    /// Diese Schreibweisen sind selten genug, um auch OHNE "Hey" davor als Weckwort zu gelten.
    static let paviPattern = "(?:[pb]a(?:v|w|f|ff|vv|ww)(?:i|y|ie|ee|ey)|pa (?:vi|wie|wi|vie))"

    private let regex: NSRegularExpression?
    private let nameOnly: NSRegularExpression?
    /// Wörter, die die Erkennung bevorzugen soll (aktive Weckwörter).
    public let contextualStrings: [String]

    /// - Parameters:
    ///   - extraPhrases: eigene Schlüsselwörter (z. B. „Jarvis“ oder „Computer“), funktionieren wie „Pavi“
    ///   - includePavi: „Pavi“ (mit Varianten) als Weckwort
    ///   - includeClaude: „Hey Claude“ (mit Varianten) als Weckwort
    ///   - keywordsNeedGreeting: eigene Schlüsselwörter nur mit „Hey“/„Hallo“/„Okay“ davor
    public init(extraPhrases: [String] = [], includePavi: Bool = true, includeClaude: Bool = true,
                keywordsNeedGreeting: Bool = false) {
        let custom = Self.cleanKeywords(extraPhrases)
        // Leerzeichen im Schlüsselwort dürfen fehlen oder mehrfach sein („Hey Jar vis“).
        let customPatterns = custom.map {
            $0.split(separator: " ").map { NSRegularExpression.escapedPattern(for: String($0)) }.joined(separator: "\\s*")
        }
        var names: [String] = []
        if includePavi { names += Self.paviNames.map(NSRegularExpression.escapedPattern(for:)) + [Self.paviPattern] }
        if includeClaude { names += Self.claudeNames.map(NSRegularExpression.escapedPattern(for:)) }
        names += customPatterns
        let greet = Self.defaultGreetings.map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|")
        // Trennzeichen optional: die Erkennung schreibt manchmal "Heypavi" zusammen.
        regex = names.isEmpty ? nil : try? NSRegularExpression(
            pattern: "\\b(?:\(greet))[\\s,!.]*(?:\(names.joined(separator: "|")))\\b", options: [.caseInsensitive])
        var alone: [String] = []
        if includePavi { alone.append(Self.paviPattern) }
        if !keywordsNeedGreeting { alone += customPatterns }
        nameOnly = alone.isEmpty ? nil : try? NSRegularExpression(
            pattern: "\\b(?:\(alone.joined(separator: "|")))\\b", options: [.caseInsensitive])

        var context: [String] = []
        if includePavi { context += ["Hey Pavi", "Pavi", "Hallo Pavi"] }
        if includeClaude { context += ["Hey Claude", "Claude"] }
        for k in extraPhrases.map({ $0.trimmingCharacters(in: .whitespaces) }) where !k.isEmpty {
            context += [k, "Hey \(k)"]
        }
        contextualStrings = context
    }

    /// Gibt es überhaupt ein aktives Weckwort?
    public var isEmpty: Bool { regex == nil && nameOnly == nil }

    /// Bereinigt eingegebene Schlüsselwörter (klein, ohne Satzzeichen, ohne Doppelte).
    public static func cleanKeywords(_ raw: [String]) -> [String] {
        var seen = Set<String>()
        return raw.map(normalize).map { $0.replacingOccurrences(of: ".", with: "") }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    public static func normalize(_ s: String) -> String {
        s.lowercased()
            .replacingOccurrences(of: "[,!?;:„“\"]", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    /// Gibt den Text nach dem LETZTEN Weckwort zurück, oder nil, wenn keins vorkommt.
    public func command(in transcript: String) -> String? {
        let text = Self.normalize(transcript)
        var bestEnd: String.Index?
        let ns = text as NSString
        for re in [regex, nameOnly].compactMap({ $0 }) {
            if let m = re.matches(in: text, range: NSRange(location: 0, length: ns.length)).last,
               let r = Range(m.range, in: text), bestEnd == nil || r.upperBound > bestEnd! {
                bestEnd = r.upperBound
            }
        }
        guard let end = bestEnd else { return nil }
        return String(text[end...]).trimmingCharacters(in: CharacterSet(charactersIn: " .,"))
    }
}

// MARK: - Lokale Befehle

public enum LocalCommand: Equatable, Sendable {
    case stop
    case newConversation
    case gestures(Bool)      // Gestensteuerung an/aus
    case voice(Bool)         // Spracherkennung (Weckwort) an/aus
    case allFeatures(Bool)   // beides
    case preview(Bool)       // Kamerabild im HUD zeigen / minimieren
    case hud(Bool)           // ganzes HUD ein-/ausblenden
    case calibrate           // Gesten-Kalibrierung öffnen
    case remember(String)    // „merk dir, dass …“
    case forget(String?)     // „vergiss das“ (nil = zuletzt gemerkt) / „vergiss, dass …“
    case forgetAll           // „vergiss alles über mich“
    case timer(seconds: Int, label: String?)
    case alarm(TimeOfDay, label: String?)
    case timerCancel
    case timerStatus
    case timerPause
    case timerResume
    /// „Spiele California Gurls auf YouTube Music“ (service nil = Standarddienst aus den Einstellungen)
    case playMusic(query: String, service: MusicService?)
    /// Medientasten: Pause/Weiter, nächster/vorheriger Titel
    case media(MediaAction)
    case openApp(String)
    case type(String)
    case key(String)
    case ask(String)   // alles andere → Claude Code
}

public enum CommandParser {
    private static func strip(_ s: String) -> String {
        s.trimmingCharacters(in: CharacterSet(charactersIn: " .,!?"))
    }

    /// "Gesten aus", "Spracherkennung an", "Kamera ausschalten", "alles aus", "hör nicht mehr zu" …
    /// Nur kurze Sätze, damit längere Anfragen an Claude ("erklär mir, wie man die Kamera anschaltet") nicht abgefangen werden.
    /// "Kamera minimieren", "Kamerabild einblenden", "Vorschau aus" …
    static func parsePreview(_ lower: String) -> LocalCommand? {
        let words = lower.split(separator: " ").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".,!?")) }
        guard words.count <= 6 else { return nil }
        let set = Set(words)
        let strong = ["kamerabild", "vorschau", "kamerafenster", "kameravorschau", "kameraansicht"]
        let showWords = ["maximieren", "einblenden", "zeigen", "anzeigen", "vergrößern", "aufklappen", "größer"]
        let hideWords = ["minimieren", "ausblenden", "verstecken", "verkleinern", "zuklappen", "kleiner", "wegmachen"]
        let mentionsCamera = !set.isDisjoint(with: strong) || set.contains("kamera")
        guard mentionsCamera else { return nil }
        if !set.isDisjoint(with: hideWords) { return .preview(false) }
        if !set.isDisjoint(with: showWords) { return .preview(true) }
        // "Kamerabild aus/an" – bei bloßer "Kamera" bleibt an/aus die Gestensteuerung.
        guard !set.isDisjoint(with: strong) else { return nil }
        if !set.isDisjoint(with: ["aus", "ausschalten", "ausmachen"]) { return .preview(false) }
        if !set.isDisjoint(with: ["an", "ein", "einschalten", "anmachen"]) { return .preview(true) }
        return nil
    }

    /// „HUD ausblenden“, „Anzeige einblenden“, „versteck dich“, „zeig dich wieder“ …
    static func parseHUD(_ lower: String) -> LocalCommand? {
        let t = lower.trimmingCharacters(in: CharacterSet(charactersIn: " .,!?"))
        if ["versteck dich", "verstecke dich", "blende dich aus", "mach dich unsichtbar", "unsichtbar"].contains(t) { return .hud(false) }
        if ["zeig dich", "zeige dich", "zeig dich wieder", "zeige dich wieder", "blende dich ein", "blende dich wieder ein",
            "mach dich sichtbar"].contains(t) { return .hud(true) }
        let words = t.split(separator: " ").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".,!?")) }
        guard words.count <= 6 else { return nil }
        let set = Set(words)
        let hudWords: Set<String> = ["hud", "hut", "hud-anzeige", "anzeige", "overlay", "oberfläche", "interface", "einblendung",
                                     "pavi-anzeige", "bildschirmanzeige", "head-up-display", "headup-display"]
        guard !set.isDisjoint(with: hudWords) else { return nil }
        if !set.isDisjoint(with: ["ausblenden", "verstecken", "weg", "unsichtbar", "ausschalten", "aus", "schließen", "ausmachen"]) {
            return .hud(false)
        }
        if !set.isDisjoint(with: ["einblenden", "zeigen", "anzeigen", "sichtbar", "einschalten", "an", "ein", "anmachen", "wieder"]) {
            return .hud(true)
        }
        return nil
    }

    static func parseToggle(_ lower: String) -> LocalCommand? {
        if ["hör nicht mehr zu", "hör auf zuzuhören", "hör auf zu zuhören", "nicht mehr zuhören"].contains(where: lower.contains) {
            return .voice(false)
        }
        let words = lower.split(separator: " ").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".,!?")) }
        guard words.count <= 6 else { return nil }
        let gestureWords = ["geste", "gesten", "gestensteuerung", "gestenerkennung", "handsteuerung", "handerkennung", "kamera", "hände", "handgesten"]
        let voiceWords = ["spracherkennung", "stimmerkennung", "sprachsteuerung", "sprachassistent", "sprachassistenten", "assistent",
                          "weckwort", "mikrofon", "sprache", "stimme", "zuhören", "spracheingabe"]
        let on = ["an", "ein", "einschalten", "anschalten", "anmachen", "aktivieren", "starten", "wieder"]
        let off = ["aus", "ausschalten", "abschalten", "ausmachen", "deaktivieren", "stoppen", "beenden", "pausieren"]
        let set = Set(words)
        let g = !set.isDisjoint(with: gestureWords)
        let v = !set.isDisjoint(with: voiceWords)
        let all = set.contains("alles") || set.contains("beides") || (g && v)
        guard g || v || all else { return nil }
        let state: Bool
        if !set.isDisjoint(with: off) { state = false } else if !set.isDisjoint(with: on) { state = true } else { return nil }
        if all { return .allFeatures(state) }
        return g ? .gestures(state) : .voice(state)
    }

    public static func parse(_ input: String) -> LocalCommand {
        let original = strip(input.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression))
        let lower = original.lowercased()

        if ["stopp", "stop", "abbrechen", "sei still", "ruhe", "halt", "schon gut", "danke das reicht"].contains(lower) {
            return .stop
        }
        if lower.contains("neues gespräch") || lower.contains("neue unterhaltung") || lower == "vergiss alles" || lower.contains("neuer chat") {
            return .newConversation
        }
        if lower.contains("kalibrier") && lower.split(separator: " ").count <= 5 { return .calibrate }
        if let memory = MemoryParser.parse(lower, original: original) { return memory }
        if let timer = TimerParser.parse(lower, original: original) { return timer }
        if let media = MusicParser.parseMedia(lower) { return media }
        if let music = MusicParser.parse(lower, original: original) { return music }
        if let hud = parseHUD(lower) { return hud }
        if let preview = parsePreview(lower) { return preview }
        if let toggle = parseToggle(lower) { return toggle }

        // "schreibe …" / "tippe …" → Text direkt eintippen (Originalschreibweise behalten)
        for prefix in ["schreibe ", "schreib ", "tippe ", "tipp "] where lower.hasPrefix(prefix) {
            let text = String(original.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            if !text.isEmpty { return .type(text) }
        }

        // "drücke Enter"
        for prefix in ["drücke ", "drück ", "taste "] where lower.hasPrefix(prefix) {
            let key = String(lower.dropFirst(prefix.count))
                .replacingOccurrences(of: "die ", with: "")
                .replacingOccurrences(of: "-taste", with: "")
                .replacingOccurrences(of: "taste", with: "")
                .trimmingCharacters(in: .whitespaces)
            if KeyNames.code(for: key) != nil { return .key(key) }
        }

        // "öffne Safari" / "starte die App Notizen" – nur kurze Befehle, sonst darf Claude ran.
        for prefix in ["öffne ", "starte ", "öffnen ", "mach "] where lower.hasPrefix(prefix) {
            var name = String(original.dropFirst(prefix.count))
            for filler in ["die app ", "die ", "das ", "den ", "app "] where name.lowercased().hasPrefix(filler) {
                name = String(name.dropFirst(filler.count))
            }
            if prefix == "mach " {
                // "mach Safari auf"
                guard name.lowercased().hasSuffix(" auf") else { break }
                name = String(name.dropLast(4))
            }
            name = strip(name)
            let words = name.split(separator: " ")
            if !name.isEmpty && words.count <= 3 && !name.lowercased().contains(" und ") {
                return .openApp(name)
            }
        }
        return .ask(original)
    }
}

/// Tastennamen (deutsch/englisch) → macOS-Tastencodes.
public enum KeyNames {
    public static let codes: [String: UInt16] = [
        "enter": 36, "return": 36, "eingabe": 36, "eingabetaste": 36, "zeilenumbruch": 36,
        "escape": 53, "esc": 53, "abbrechen": 53,
        "tab": 48, "tabulator": 48,
        "leertaste": 49, "leerzeichen": 49, "space": 49,
        "löschen": 51, "rücktaste": 51, "backspace": 51, "entfernen": 117,
        "pfeil hoch": 126, "hoch": 126, "nach oben": 126,
        "pfeil runter": 125, "runter": 125, "nach unten": 125,
        "pfeil links": 123, "links": 123, "pfeil rechts": 124, "rechts": 124,
    ]

    public static func code(for name: String) -> UInt16? {
        codes[name.lowercased().trimmingCharacters(in: .whitespaces)]
    }
}

// MARK: - Claude-Code-Ausgabe (stream-json)

public enum ClaudeEvent: Equatable, Sendable {
    case sessionStarted(id: String)
    case assistantText(String)
    case toolUse(name: String)
    case result(text: String, sessionId: String?, isError: Bool)
    /// Teilstück einer Antwort, während Claude noch schreibt (--include-partial-messages).
    case textDelta(String)
    /// Ein Textblock ist fertig geschrieben.
    case blockEnd
}

public enum ClaudeStreamParser {
    /// Wertet eine Zeile von `claude -p --output-format stream-json --verbose` aus.
    public static func parse(line: String) -> [ClaudeEvent] {
        guard let data = line.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = obj["type"] as? String else { return [] }
        switch type {
        case "system":
            if (obj["subtype"] as? String) == "init", let id = obj["session_id"] as? String {
                return [.sessionStarted(id: id)]
            }
        case "stream_event":
            guard let event = obj["event"] as? [String: Any], let kind = event["type"] as? String else { return [] }
            if kind == "content_block_delta", let delta = event["delta"] as? [String: Any],
               (delta["type"] as? String) == "text_delta", let text = delta["text"] as? String {
                return [.textDelta(text)]
            }
            if kind == "content_block_stop" { return [.blockEnd] }
        case "assistant":
            guard let msg = obj["message"] as? [String: Any],
                  let content = msg["content"] as? [[String: Any]] else { return [] }
            return content.compactMap { block in
                switch block["type"] as? String {
                case "text":
                    if let t = block["text"] as? String, !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        return .assistantText(t)
                    }
                case "tool_use":
                    return .toolUse(name: block["name"] as? String ?? "Werkzeug")
                default: break
                }
                return nil
            }
        case "result":
            let isError = (obj["is_error"] as? Bool) ?? ((obj["subtype"] as? String) != "success")
            let text = (obj["result"] as? String) ?? ""
            return [.result(text: text, sessionId: obj["session_id"] as? String, isError: isError)]
        default:
            break
        }
        return []
    }
}

// MARK: - Text fürs Vorlesen

public enum SpeechText {
    /// Entfernt Markdown, Codeblöcke und Links, damit die Antwort natürlich vorgelesen wird.
    public static func clean(_ s: String) -> String {
        var t = s
        // Codeblöcke ganz weglassen
        t = t.replacingOccurrences(of: "```[\\s\\S]*?```", with: " ", options: .regularExpression)
        // [Text](url) → Text
        t = t.replacingOccurrences(of: "\\[([^\\]]+)\\]\\([^)]+\\)", with: "$1", options: .regularExpression)
        // nackte URLs kürzen
        t = t.replacingOccurrences(of: "https?://\\S+", with: "Link", options: .regularExpression)
        // Überschriften, Aufzählungszeichen, Hervorhebungen
        t = t.replacingOccurrences(of: "(?m)^\\s{0,3}#{1,6}\\s*", with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: "(?m)^\\s*[-*•]\\s+", with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: "[*_`~]{1,3}", with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: "\\n{2,}", with: "\n", options: .regularExpression)
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Macht Text "sprechbar": Abkürzungen, Einheiten, Uhrzeiten und Symbole ausschreiben, Emojis entfernen.
    public static func speakable(_ s: String) -> String {
        var t = clean(s)
        let rules: [(String, String)] = [
            ("\\b([01]?\\d|2[0-3]):00(\\s?Uhr)?\\b", "$1 Uhr"),
            ("\\b([01]?\\d|2[0-3]):([0-5]\\d)(\\s?Uhr)?\\b", "$1 Uhr $2"),
            ("(\\d)\\s?°\\s?C\\b", "$1 Grad"),
            ("(\\d)\\s?°", "$1 Grad"),
            ("(\\d)\\s?%", "$1 Prozent"),
            ("(\\d)\\s?€", "$1 Euro"),
            ("€\\s?(\\d+)", "$1 Euro"),
            ("(\\d)\\s?km/h", "$1 Kilometer pro Stunde"),
            ("(\\d)\\s?km\\b", "$1 Kilometer"),
            ("\\bz\\.\\s?B\\.", "zum Beispiel"),
            ("\\bd\\.\\s?h\\.", "das heißt"),
            ("\\bu\\.\\s?a\\.", "unter anderem"),
            ("\\bbzw\\.", "beziehungsweise"),
            ("\\busw\\.", "und so weiter"),
            ("\\bca\\.", "circa"),
            ("\\bNr\\.", "Nummer"),
            ("\\bggf\\.", "gegebenenfalls"),
            ("\\bevtl\\.", "eventuell"),
            ("\\binkl\\.", "inklusive"),
            ("\\s&\\s", " und "),
            ("\\s[–—-]\\s", ", "),
            ("[()\\[\\]]", ", "),
        ]
        for (pattern, template) in rules {
            t = t.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
        }
        // Emojis und Piktogramme entfernen (Ziffern bleiben).
        t = String(String.UnicodeScalarView(t.unicodeScalars.filter {
            !($0.properties.isEmojiPresentation || ($0.properties.isEmoji && $0.value > 0x2000))
        }))
        t = t.replacingOccurrences(of: "\\s+([,.!?])", with: "$1", options: .regularExpression)
        t = t.replacingOccurrences(of: ",\\s*,+", with: ",", options: .regularExpression)
        t = t.replacingOccurrences(of: "[ \\t]+", with: " ", options: .regularExpression)
        return t.trimmingCharacters(in: CharacterSet(charactersIn: " ,\n"))
    }

    /// Teilt Text in Sätze, damit zwischen ihnen natürliche Pausen entstehen.
    public static func sentences(_ s: String) -> [String] {
        var out: [String] = []
        for line in s.split(whereSeparator: \.isNewline) {
            var current = ""
            let chars = Array(line)
            for (i, c) in chars.enumerated() {
                current.append(c)
                let next = i + 1 < chars.count ? chars[i + 1] : " "
                if ".!?".contains(c) && next == " " {
                    // Keine Trennung nach Zahlen wie "3." oder einzelnen Buchstaben.
                    let before = current.dropLast().last
                    if c == "." && (before?.isNumber ?? false) { continue }
                    out.append(current.trimmingCharacters(in: .whitespaces))
                    current = ""
                }
            }
            let rest = current.trimmingCharacters(in: .whitespaces)
            if !rest.isEmpty { out.append(rest) }
        }
        return out.filter { !$0.isEmpty }
    }
}

// MARK: - Transkript über Pausen hinweg

/// Apples Spracherkennung beginnt nach einer Sprechpause oft einen neuen Abschnitt: Das Transkript
/// enthält dann nur noch das neu Gesagte. Dieser Baustein setzt die Abschnitte wieder zusammen.
public struct TranscriptAccumulator: Sendable {
    private var committed = ""
    private var current = ""

    public init() {}

    /// Neues (Teil-)Ergebnis der Erkennung.
    public mutating func update(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespaces)
        if !current.isEmpty && !t.isEmpty && !Self.continues(current, with: t) {
            committed = Self.join(committed, current)
        }
        current = t
    }

    /// Die laufende Erkennung ist beendet; das nächste Ergebnis beginnt sicher einen neuen Abschnitt.
    public mutating func commitSegment() {
        committed = Self.join(committed, current)
        current = ""
    }

    public mutating func reset() {
        committed = ""
        current = ""
    }

    public var text: String { Self.join(committed, current) }

    /// Ist `next` eine Fortsetzung/Korrektur von `previous` (gleicher Abschnitt)?
    static func continues(_ previous: String, with next: String) -> Bool {
        let a = Array(WakeWordMatcher.normalize(previous))
        let b = Array(WakeWordMatcher.normalize(next))
        var common = 0
        while common < min(a.count, b.count) && a[common] == b[common] { common += 1 }
        // Gleicher Anfang → derselbe Abschnitt (die Erkennung korrigiert meist nur das Ende).
        return common >= min(3, a.count, b.count)
    }

    private static func join(_ a: String, _ b: String) -> String {
        if a.isEmpty { return b }
        if b.isEmpty { return a }
        return a + " " + b
    }
}


// MARK: - Vorlesen, während Claude noch schreibt

/// Sammelt Textstücke und gibt fertige Sätze heraus, sobald sie vollständig sind.
public struct SentenceStreamer: Sendable {
    private var buffer = ""
    /// Abkürzungen, nach denen ein Punkt keinen Satz beendet.
    private static let abbreviations: Set<String> = ["z", "b", "bzw", "ca", "usw", "d", "h", "nr", "u", "a", "ggf",
                                                     "evtl", "inkl", "dr", "str", "vgl", "etc", "min", "max", "ggü"]

    public init() {}

    public mutating func append(_ text: String) -> [String] {
        buffer += text
        var out: [String] = []
        var start = buffer.startIndex
        var i = buffer.startIndex
        while i < buffer.endIndex {
            let c = buffer[i]
            let next = buffer.index(after: i)
            let isEnd: Bool
            if c == "\n" {
                isEnd = true
            } else if ".!?".contains(c), next < buffer.endIndex, buffer[next].isWhitespace {
                isEnd = c != "." || !Self.isAbbreviationOrNumber(buffer[start..<i])
            } else {
                isEnd = false
            }
            if isEnd {
                let sentence = buffer[start...i].trimmingCharacters(in: .whitespacesAndNewlines)
                if !sentence.isEmpty { out.append(sentence) }
                start = next
            }
            i = next
        }
        buffer = String(buffer[start...])
        return out
    }

    /// Rest ausgeben (am Ende eines Textblocks).
    public mutating func flush() -> String? {
        let rest = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        buffer = ""
        return rest.isEmpty ? nil : rest
    }

    private static func isAbbreviationOrNumber(_ before: Substring) -> Bool {
        guard let last = before.split(whereSeparator: { $0 == " " || $0 == "\n" }).last else { return false }
        if last.allSatisfy(\.isNumber) { return true }               // „3. Mai“
        let word = last.lowercased().split(separator: ".").last.map(String.init) ?? ""
        return abbreviations.contains(word)
    }
}

// MARK: - Fragen zum Bildschirm

public enum ScreenIntent {
    private static let phrases = [
        "bildschirm", "screen", "was steht hier", "was steht da", "was ist das hier", "was ist das da", "was siehst du",
        "schau dir das an", "guck dir das an", "schau mal hier", "guck mal hier", "lies das vor", "lies mir das vor",
        "lies vor", "diese seite", "dieser seite", "dieses fenster", "diesem fenster", "diesen text", "dieser text",
        "diesem text", "das hier", "hier zu sehen", "markierte", "markierten", "diese fehlermeldung", "diese mail",
        "diese e-mail", "dieses bild", "dieses dokument", "auf der seite", "im fenster",
    ]

    /// Bezieht sich die Frage auf das, was gerade zu sehen ist?
    public static func refersToScreen(_ text: String) -> Bool {
        let t = WakeWordMatcher.normalize(text)
        return phrases.contains { t.contains($0) }
    }
}

// MARK: - Unterbrechen, während Pavi spricht

public enum Interruption: Equatable, Sendable {
    case stop
    /// „Hey Pavi …“ – mit dem Rest als neuem Befehl (kann leer sein).
    case command(String)
}

public enum InterruptDetector {
    static let stopPhrases = ["stopp", "stop", "sei still", "hör auf", "aufhören", "ruhe bitte", "pavi stopp", "danke das reicht"]

    /// - Parameters:
    ///   - heard: was das Mikrofon gerade hört (kann Pavis eigene Stimme aus dem Lautsprecher enthalten)
    ///   - speaking: was Pavi gerade sagt – Wörter daraus gelten als Echo und lösen nichts aus
    public static func check(heard: String, speaking: String, matcher: WakeWordMatcher) -> Interruption? {
        let h = WakeWordMatcher.normalize(heard)
        let own = WakeWordMatcher.normalize(speaking)
        if let cmd = matcher.command(in: h), matcher.command(in: own) == nil {
            return .command(cmd)
        }
        for phrase in stopPhrases where containsWords(h, phrase) && !containsWords(own, phrase) {
            return .stop
        }
        return nil
    }

    private static func containsWords(_ text: String, _ phrase: String) -> Bool {
        let pattern = "\\b" + NSRegularExpression.escapedPattern(for: phrase) + "\\b"
        return text.range(of: pattern, options: .regularExpression) != nil
    }
}
