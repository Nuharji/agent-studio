import Foundation

// MARK: - Pavis KI: Claude oder ChatGPT (eingestellt in Agent Studio → Einstellungen → Pavi)

/// Die gemeinsame Einstellung `~/Library/Application Support/Studio/pavi.json` — dieselbe Datei lesen auch die
/// anderen Studio-Apps (`pavilink.rs` in Agent Studio).
public struct PaviAISettings: Codable, Equatable, Sendable {
    /// "claude" oder "chatgpt" ("" = Claude zuerst).
    public var engine: String = ""
    public var claudeModel: String = ""
    public var chatgptModel: String = ""
    /// Eigene Pfade der Programme (aus Agent Studio).
    public var claude: String = ""
    public var codex: String = ""

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        engine = (try? c.decode(String.self, forKey: .engine)) ?? ""
        claudeModel = (try? c.decode(String.self, forKey: .claudeModel)) ?? ""
        chatgptModel = (try? c.decode(String.self, forKey: .chatgptModel)) ?? ""
        claude = (try? c.decode(String.self, forKey: .claude)) ?? ""
        codex = (try? c.decode(String.self, forKey: .codex)) ?? ""
    }

    public static var fileURL: URL {
        URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support/Studio/pavi.json")
    }

    public static func parse(_ data: Data) -> PaviAISettings {
        (try? JSONDecoder().decode(PaviAISettings.self, from: data)) ?? PaviAISettings()
    }

    /// Wird vor jeder Frage gelesen: eine Änderung in Agent Studio gilt sofort.
    public static func load() -> PaviAISettings {
        guard let data = try? Data(contentsOf: fileURL) else { return PaviAISettings() }
        return parse(data)
    }

    public var wantsChatGPT: Bool { engine == "chatgpt" }
}

public enum PaviEngine: String, Sendable {
    case claude, chatgpt

    /// Die eingestellte KI, wenn sie da ist, sonst die andere (Claude zuerst); nil = keine.
    public static func pick(wantsChatGPT: Bool, claude: Bool, codex: Bool) -> PaviEngine? {
        if wantsChatGPT && codex { return .chatgpt }
        if claude { return .claude }
        if codex { return .chatgpt }
        return nil
    }

    public var displayName: String { self == .chatgpt ? "ChatGPT" : "Claude Code" }
}

// MARK: - Codex-Ausgabe (`codex exec --json`)

public enum CodexStreamParser {
    /// Wertet eine Zeile von `codex exec --json` aus — als dieselben Ereignisse wie bei Claude Code.
    public static func parse(line: String) -> [ClaudeEvent] {
        guard let data = line.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = obj["type"] as? String else { return [] }
        let item = obj["item"] as? [String: Any]
        switch type {
        case "thread.started":
            if let id = obj["thread_id"] as? String { return [.sessionStarted(id: id)] }
        case "item.started":
            if (item?["type"] as? String) == "command_execution" { return [.toolUse(name: "Befehl")] }
            if (item?["type"] as? String) == "web_search" { return [.toolUse(name: "Websuche")] }
        case "item.completed":
            if (item?["type"] as? String) == "agent_message", let t = item?["text"] as? String,
               !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return [.assistantText(t)]
            }
        case "turn.completed":
            return [.result(text: "", sessionId: nil, isError: false)]
        case "turn.failed":
            let msg = ((obj["error"] as? [String: Any])?["message"] as? String) ?? "ChatGPT hat nicht geantwortet."
            return [.result(text: msg, sessionId: nil, isError: true)]
        default:
            break
        }
        return []
    }

    /// Die Argumente von `codex` für eine Frage (der Text geht an die Eingabe). Ohne Vollzugriff arbeitet Codex in
    /// seiner Sandbox (Schreiben nur im Arbeitsordner), mit Vollzugriff ohne – wie Claude mit `--dangerously-skip-permissions`.
    public static func arguments(systemPrompt: String, model: String, extraDirs: [String], fullAccess: Bool,
                                 web: Bool, resume: String?) -> [String] {
        var args = ["exec", "--json", "--skip-git-repo-check", "--ignore-user-config", "--ignore-rules"]
        if fullAccess {
            args += ["--dangerously-bypass-approvals-and-sandbox"]
        } else {
            args += ["--sandbox", "workspace-write"]
            for dir in extraDirs { args += ["--add-dir", dir] }
        }
        func toml(_ s: String) -> String {
            let data = (try? JSONSerialization.data(withJSONObject: [s], options: [.withoutEscapingSlashes])) ?? Data("[\"\"]".utf8)
            let arr = String(data: data, encoding: .utf8) ?? "[\"\"]"
            return String(arr.dropFirst().dropLast())   // ["…"] → "…" (ein JSON-String ist ein gültiger TOML-String)
        }
        args += ["-c", "approval_policy=\(toml("never"))",
                 "-c", "sandbox_workspace_write.network_access=\(web)",
                 "-c", "web_search=\(toml(web ? "live" : "disabled"))",
                 "-c", "developer_instructions=\(toml(systemPrompt))"]
        let m = model.trimmingCharacters(in: .whitespaces)
        if !m.isEmpty && m != "chatgpt" { args += ["--model", m] }
        if let resume, !resume.isEmpty { args += ["resume", resume] }
        args.append("-")
        return args
    }
}
