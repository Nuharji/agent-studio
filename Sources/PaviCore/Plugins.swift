import Foundation

// MARK: - Plugin-Beschreibung (plugin.json)

/// Ein Plugin erweitert Pavi für eine App (z. B. Blender) oder überall:
/// eigene Sprachbefehle, Wissen für Claude, andere Tasten für Gesten und optional MCP-Server.
///
/// Liegt als `plugin.json` in einem eigenen Ordner:
/// `~/Library/Application Support/Pavi/Plugins/<name>/plugin.json` (eigene) oder im App-Bundle (mitgeliefert).
public struct PluginManifest: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var description: String?
    /// Bundle-IDs der Apps, in denen das Plugin gilt. Leer = überall.
    public var apps: [String]
    /// Was der Nutzer einmalig einrichten muss (wird in den Einstellungen angezeigt).
    public var setup: String?
    /// Wird an Claudes Systemanweisung angehängt, solange die App vorne ist. `{pluginDir}` = Plugin-Ordner.
    public var claudeContext: String?
    public var commands: [PluginCommand]
    /// Andere Tasten für Gesten in dieser App, z. B. ["zoomIn": "num+"].
    public var gestureKeys: [String: String]?
    /// TCP-Port einer Brücke in der App (Aktion `bridge`), z. B. das Blender-Add-on.
    public var bridgePort: Int?
    /// MCP-Server, die Claude in dieser App bekommt (wie in Claudes `--mcp-config`).
    public var mcpServers: [String: MCPServer]?
    /// Zusätzlich erlaubte Claude-Werkzeuge, z. B. "Bash({paviCLI} --bridge:*)".
    public var claudeTools: [String]?

    public init(id: String, name: String, description: String? = nil, apps: [String] = [], setup: String? = nil,
                claudeContext: String? = nil, commands: [PluginCommand] = [], gestureKeys: [String: String]? = nil,
                bridgePort: Int? = nil, mcpServers: [String: MCPServer]? = nil, claudeTools: [String]? = nil) {
        self.id = id
        self.name = name
        self.description = description
        self.apps = apps
        self.setup = setup
        self.claudeContext = claudeContext
        self.commands = commands
        self.gestureKeys = gestureKeys
        self.bridgePort = bridgePort
        self.mcpServers = mcpServers
        self.claudeTools = claudeTools
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? id
        description = try c.decodeIfPresent(String.self, forKey: .description)
        apps = try c.decodeIfPresent([String].self, forKey: .apps) ?? []
        setup = try c.decodeIfPresent(String.self, forKey: .setup)
        claudeContext = try c.decodeIfPresent(String.self, forKey: .claudeContext)
        commands = try c.decodeIfPresent([PluginCommand].self, forKey: .commands) ?? []
        gestureKeys = try c.decodeIfPresent([String: String].self, forKey: .gestureKeys)
        bridgePort = try c.decodeIfPresent(Int.self, forKey: .bridgePort)
        mcpServers = try c.decodeIfPresent([String: MCPServer].self, forKey: .mcpServers)
        claudeTools = try c.decodeIfPresent([String].self, forKey: .claudeTools)
    }

    /// Gilt das Plugin für diese App?
    public func applies(to bundleID: String?) -> Bool {
        apps.isEmpty || bundleID.map { id in apps.contains { $0.caseInsensitiveCompare(id) == .orderedSame } } == true
    }
}

public struct PluginCommand: Codable, Sendable, Equatable {
    /// Sätze, die den Befehl auslösen. `{name}` fängt ein Wort/eine Zahl, z. B. „gehe zu frame {n}“.
    public var phrases: [String]
    public var action: PluginAction
    /// Kurze Bestätigung im HUD (und bei `speak: true` auch gesprochen).
    public var reply: String?
    public var speak: Bool?

    public init(phrases: [String], action: PluginAction, reply: String? = nil, speak: Bool? = nil) {
        self.phrases = phrases
        self.action = action
        self.reply = reply
        self.speak = speak
    }
}

/// Was ein Befehl tut. Genau ein Feld gesetzt; in Texten werden `{name}` aus dem Satz ersetzt.
public struct PluginAction: Codable, Sendable, Equatable {
    /// Tastenkürzel, mehrere nacheinander mit Leerzeichen: "cmd+s", "F12", "num1", "shift+a".
    public var keys: String?
    /// Text tippen.
    public var text: String?
    /// Shell-Befehl (zsh). `PAVI_PLUGIN_DIR` zeigt auf den Plugin-Ordner.
    public var shell: String?
    public var applescript: String?
    public var url: String?
    /// Nachricht an die Brücke der App (`bridgePort`), z. B. Python-Code für Blender.
    public var bridge: String?

    public init(keys: String? = nil, text: String? = nil, shell: String? = nil, applescript: String? = nil,
                url: String? = nil, bridge: String? = nil) {
        self.keys = keys
        self.text = text
        self.shell = shell
        self.applescript = applescript
        self.url = url
        self.bridge = bridge
    }

    /// Alle Platzhalter `{name}` durch die gefangenen Werte ersetzen.
    public func filled(_ values: [String: String]) -> PluginAction {
        func f(_ s: String?) -> String? {
            guard var s else { return nil }
            for (k, v) in values { s = s.replacingOccurrences(of: "{\(k)}", with: v) }
            return s
        }
        return PluginAction(keys: f(keys), text: f(text), shell: f(shell), applescript: f(applescript), url: f(url), bridge: f(bridge))
    }
}

public struct MCPServer: Codable, Sendable, Equatable {
    public var command: String
    public var args: [String]?
    public var env: [String: String]?

    public init(command: String, args: [String]? = nil, env: [String: String]? = nil) {
        self.command = command
        self.args = args
        self.env = env
    }
}

// MARK: - Sprachbefehle zuordnen

public enum PluginMatcher {
    public struct Match: Equatable, Sendable {
        public var pluginID: String
        public var command: PluginCommand
        public var values: [String: String]
    }

    /// Satz normalisieren: klein, ohne Satzzeichen und Füllwörter („bitte“, „mal“).
    static func normalize(_ s: String) -> String {
        let cleaned = s.lowercased()
            .map { $0.isLetter || $0.isNumber || $0 == " " || $0 == "{" || $0 == "}" || $0 == "." ? $0 : " " }
        let words = String(cleaned).split(separator: " ").map(String.init)
            .filter { !["bitte", "mal", "doch", "jetzt"].contains($0) }
        return words.joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: "."))
    }

    /// Erster passender Befehl der Plugins, die für die App im Vordergrund gelten.
    /// App-spezifische Plugins gehen vor globalen.
    public static func match(_ text: String, plugins: [PluginManifest], frontmost: String?) -> Match? {
        let input = normalize(text)
        guard !input.isEmpty else { return nil }
        let active = plugins.filter { $0.applies(to: frontmost) }.sorted { !$0.apps.isEmpty && $1.apps.isEmpty }
        for plugin in active {
            for command in plugin.commands {
                for phrase in command.phrases {
                    if let values = matchPhrase(normalize(phrase), input) {
                        return Match(pluginID: plugin.id, command: command, values: values)
                    }
                }
            }
        }
        return nil
    }

    /// „gehe zu frame {n}“ gegen „gehe zu frame 25“ → ["n": "25"].
    static func matchPhrase(_ phrase: String, _ input: String) -> [String: String]? {
        guard phrase.contains("{") else { return phrase == input ? [:] : nil }
        var names: [String] = []
        var pattern = "^"
        var rest = Substring(phrase)
        while let open = rest.firstIndex(of: "{"), let close = rest[open...].firstIndex(of: "}") {
            pattern += NSRegularExpression.escapedPattern(for: String(rest[..<open]))
            names.append(String(rest[rest.index(after: open)..<close]))
            pattern += "(.+?)"
            rest = rest[rest.index(after: close)...]
        }
        pattern += NSRegularExpression.escapedPattern(for: String(rest)) + "$"
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: input, range: NSRange(input.startIndex..., in: input)) else { return nil }
        var values: [String: String] = [:]
        for (i, name) in names.enumerated() {
            if let r = Range(m.range(at: i + 1), in: input) {
                let v = String(input[r])
                if let n = GermanNumber.parse(v) {
                    values[name] = n == n.rounded() ? String(Int(n)) : String(n)
                } else {
                    values[name] = v
                }
            }
        }
        return values
    }
}

// MARK: - Tastenkürzel

/// "cmd+shift+s", "F12", "num1" → Tastencode bzw. Zeichen plus Sondertasten.
public struct KeyCombo: Equatable, Sendable {
    public enum Modifier: String, Sendable { case command, shift, option, control, function }
    public enum Key: Equatable, Sendable {
        /// Fester Tastencode (F-Tasten, Ziffernblock, Pfeile …)
        case code(UInt16, numericPad: Bool)
        /// Zeichen – der Tastencode hängt von der Tastaturbelegung ab und wird erst in der App ermittelt.
        case character(String)
    }

    public var modifiers: [Modifier]
    public var key: Key

    public init(modifiers: [Modifier], key: Key) {
        self.modifiers = modifiers
        self.key = key
    }

    static let fixed: [String: UInt16] = {
        var m: [String: UInt16] = [
            "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97, "f7": 98, "f8": 100,
            "f9": 101, "f10": 109, "f11": 103, "f12": 111,
            "home": 115, "pos1": 115, "end": 119, "ende": 119, "pageup": 116, "pagedown": 121,
            "up": 126, "down": 125, "left": 123, "right": 124,
            "delete": 117, "forwarddelete": 117,
        ]
        for (k, v) in KeyNames.codes where !k.contains(" ") { m[k] = v }
        return m
    }()

    static let numpad: [String: UInt16] = [
        "num0": 82, "num1": 83, "num2": 84, "num3": 85, "num4": 86, "num5": 87, "num6": 88, "num7": 89,
        "num8": 91, "num9": 92, "num+": 69, "num-": 78, "num*": 67, "num/": 75, "num.": 65, "numenter": 76,
    ]

    /// Mehrere Kürzel nacheinander, durch Leerzeichen getrennt: "g x" = erst G, dann X.
    public static func parseSequence(_ spec: String) -> [KeyCombo]? {
        let parts = spec.split(separator: " ").map(String.init)
        let combos = parts.compactMap(parse)
        return combos.count == parts.count && !combos.isEmpty ? combos : nil
    }

    public static func parse(_ spec: String) -> KeyCombo? {
        // „+“ als Taste: "cmd++" bzw. "num+"
        var tokens: [String] = []
        var current = ""
        for ch in spec.lowercased() {
            if ch == "+" && !current.isEmpty && current != "num" {
                tokens.append(current)
                current = ""
            } else {
                current.append(ch)
            }
        }
        tokens.append(current)
        guard let keyName = tokens.last, !keyName.isEmpty else { return nil }
        var mods: [Modifier] = []
        for t in tokens.dropLast() {
            switch t {
            case "cmd", "command", "⌘": mods.append(.command)
            case "shift", "⇧": mods.append(.shift)
            case "alt", "opt", "option", "⌥": mods.append(.option)
            case "ctrl", "control", "strg", "⌃": mods.append(.control)
            case "fn": mods.append(.function)
            default: return nil
            }
        }
        if let code = numpad[keyName] { return KeyCombo(modifiers: mods, key: .code(code, numericPad: true)) }
        if let code = fixed[keyName] { return KeyCombo(modifiers: mods, key: .code(code, numericPad: false)) }
        if keyName.count == 1 { return KeyCombo(modifiers: mods, key: .character(keyName)) }
        return nil
    }
}
