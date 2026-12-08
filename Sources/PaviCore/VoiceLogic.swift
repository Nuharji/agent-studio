import Foundation

// MARK: - Weckwort

/// Findet das Weckwort ("Hey Pavi", "Hey Claude", …) in einem laufenden Transkript.
/// Die Spracherkennung schreibt "Claude" auf Deutsch oft als "Cloud", "Klaud" o. ä. – daher die Varianten.
public struct WakeWordMatcher: Sendable {
    public static let defaultGreetings = ["hey", "hei", "hej", "hay", "hi", "he", "ey", "hallo", "ok", "okay", "o.k."]
    public static let defaultNames = ["pavi", "pawi", "pavy", "pavie", "pavee", "pa vi", "pa wie", "paffi", "bavi", "bawi",
                                      "claude", "claud", "cloud", "clod", "klod", "klaud", "klaut", "clode", "glod"]
    /// "Pavi" ist kein deutsches Wort; die Erkennung schreibt es z. B. als "Pawi", "Pavy", "Bavi", "Paffi".
    /// Diese Schreibweisen sind selten genug, um auch OHNE "Hey" davor als Weckwort zu gelten.
    static let paviPattern = "(?:[pb]a(?:v|w|f|ff|vv|ww)(?:i|y|ie|ee|ey)|pa (?:vi|wie|wi|vie))"
    /// Für die Apple-Spracherkennung: diese Wörter bevorzugt erkennen.
    public static let contextualStrings = ["Hey Pavi", "Pavi", "Hey Claude", "Claude", "Hallo Pavi"]

    private let regex: NSRegularExpression?
    private let nameOnly: NSRegularExpression?
    private let extraPhrases: [String]

    /// - Parameter extraPhrases: zusätzliche, vom Nutzer eingetragene Weckwörter (ganze Phrasen).
    public init(extraPhrases: [String] = []) {
        let greet = Self.defaultGreetings.map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|")
        let names = Self.defaultNames.map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|")
        // Trennzeichen optional: die Erkennung schreibt manchmal "Heypavi" zusammen.
        regex = try? NSRegularExpression(pattern: "\\b(?:\(greet))[\\s,!.]*(?:\(names)|\(Self.paviPattern))\\b",
                                         options: [.caseInsensitive])
        nameOnly = try? NSRegularExpression(pattern: "\\b\(Self.paviPattern)\\b", options: [.caseInsensitive])
        self.extraPhrases = extraPhrases.map { Self.normalize($0) }.filter { !$0.isEmpty }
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
        for phrase in extraPhrases {
            if let r = text.range(of: phrase, options: .backwards), bestEnd == nil || r.upperBound > bestEnd! {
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
    case gestures(Bool)
    case openApp(String)
    case type(String)
    case key(String)
    case ask(String)   // alles andere → Claude Code
}

public enum CommandParser {
    private static func strip(_ s: String) -> String {
        s.trimmingCharacters(in: CharacterSet(charactersIn: " .,!?"))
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
        if lower.contains("gestensteuerung") || lower.contains("gestenerkennung") || lower.contains("handsteuerung") {
            let on = ["an", "ein", "einschalten", "anschalten", "aktivieren", "starten"]
            let off = ["aus", "ausschalten", "abschalten", "deaktivieren", "stoppen", "beenden", "pausieren"]
            let words = Set(lower.split(separator: " ").map(String.init))
            if !words.isDisjoint(with: off) { return .gestures(false) }
            if !words.isDisjoint(with: on) { return .gestures(true) }
        }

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
}
