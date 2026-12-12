import Foundation
import PaviCore

/// Startet Claude Code headless (`claude -p`) – oder ChatGPT über OpenAIs Codex-CLI (`codex exec`), wenn das in
/// Agent Studio → Einstellungen → Pavi so eingestellt ist – und liefert die Antwort Stück für Stück.
final class ClaudeRunner {
    private(set) var sessionId: String?
    /// Mit welcher KI das laufende Gespräch geführt wird (ein Wechsel beginnt ein neues).
    private var sessionEngine: PaviEngine?
    private var lastUse: Date?
    private var process: Process?

    /// Nach so langer Pause beginnt automatisch ein neues Gespräch.
    static let conversationTimeout: TimeInterval = 15 * 60

    static func systemPrompt(userName: String, memories: [String] = [], pluginContext: String? = nil) -> String {
        var prompt = baseSystemPrompt
        if let pluginContext {
            prompt += "\n- Plugins für die App, die gerade vorne ist:\n" + pluginContext
        }
        if !memories.isEmpty {
            let who = userName.isEmpty ? "Der Nutzer" : userName
            prompt += "\n- \(who) hat dich gebeten, dir Folgendes zu merken (in eigenen Worten, „ich“ = \(who)). "
                + "Nutze es, wenn es zur Frage passt, und zähl es nicht ungefragt auf:\n"
                + memories.map { "  • \($0)" }.joined(separator: "\n")
            prompt += "\n- Neues merkst du dir nicht selbst – \(who) kann „merk dir, dass …“ sagen, dann speichert Pavi es."
        }
        guard !userName.isEmpty else { return prompt }
        return prompt + """

        - Die Person, mit der du sprichst, heißt \(userName). Sprich sie in JEDER Antwort mit ihrem Namen „\(userName)“ an, \
        natürlich eingebaut, z. B. „Klar, \(userName), …“ oder „Das ist erledigt, \(userName).“
        """
    }

    static let baseSystemPrompt = """
    Du bist Pavi, ein Sprachassistent, der auf dem Mac des Nutzers läuft. Der Nutzer spricht mit dir; \
    seine Worte kommen aus einer Spracherkennung und können Erkennungsfehler enthalten. Deine Antwort wird laut vorgelesen.
    Regeln:
    - Antworte immer auf Deutsch und kurz: meistens ein bis drei Sätze.
    - Schreibe reinen gesprochenen Text: kein Markdown, keine Listen, keine Tabellen, keine Code-Blöcke, keine Emojis, keine URLs.
    - Zahlen, Uhrzeiten und Einheiten so schreiben, wie man sie spricht.
    - Wenn der Nutzer möchte, dass du etwas am Mac tust (Apps öffnen oder steuern, Musik, Lautstärke, Fenster, Dateien, \
    Erinnerungen, Kalender, Webseiten, Systemeinstellungen …), dann tu es direkt mit deinen Werkzeugen, z. B. mit `open`, \
    `osascript` (AppleScript oder JavaScript for Automation) oder `shortcuts run`, und sag danach in einem kurzen Satz, was du getan hast.
    - Wenn eine Aufgabe länger dauert, sag zuerst in einem Satz, was du vorhast.
    - Frag nach, bevor du etwas Unumkehrbares tust (Dateien löschen, Nachrichten oder E-Mails senden, etwas kaufen). \
    Der Nutzer kann dir in der nächsten Nachricht mündlich antworten.
    """

    enum RunnerError: LocalizedError {
        case notFound
        var errorDescription: String? { "Weder Claude Code noch ChatGPT (Codex) wurden gefunden. Trag den Pfad in den Einstellungen ein." }
    }

    var isRunning: Bool { process?.isRunning ?? false }

    func reset() {
        sessionId = nil
    }

    func cancel() {
        process?.terminate()
    }

    struct Options {
        var executable: String
        var model: String
        var workDir: String
        var allowedTools: String
        var fullAccess: Bool
        var userName: String = ""
        var memories: [String] = []
        /// Zusätzliche Ordner, auf die Claude zugreifen darf (z. B. für Bildschirmfotos).
        var extraDirs: [String] = []
        /// Wissen aus Plugins für die App im Vordergrund (z. B. wie Claude Blender steuert).
        var pluginContext: String? = nil
        /// MCP-Konfiguration aus Plugins.
        var mcpConfig: String? = nil
        /// Welche KI antwortet (Agent Studio → Einstellungen → Pavi).
        var engine: PaviEngine = .claude
        /// Internet erlaubt (für ChatGPT; bei Claude regeln das die erlaubten Werkzeuge).
        var web: Bool = true
    }

    /// - onEvent: jedes Ereignis (Main-Thread)
    /// - onFinish: Ende mit Fehlertext oder nil (Main-Thread)
    func ask(_ prompt: String, options: Options,
             onEvent: @escaping (ClaudeEvent) -> Void,
             onFinish: @escaping (String?) -> Void) {
        if let last = lastUse, Date().timeIntervalSince(last) > Self.conversationTimeout {
            sessionId = nil
        }
        lastUse = Date()
        if sessionEngine != options.engine { sessionId = nil }
        sessionEngine = options.engine
        run(prompt, options: options, resume: sessionId, onEvent: onEvent, onFinish: onFinish)
    }

    private func run(_ prompt: String, options: Options, resume: String?,
                     onEvent: @escaping (ClaudeEvent) -> Void,
                     onFinish: @escaping (String?) -> Void) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: options.executable)
        // --include-partial-messages: Text kommt Stück für Stück → Pavi kann schon vorlesen, während Claude schreibt.
        let system = Self.systemPrompt(userName: options.userName, memories: options.memories, pluginContext: options.pluginContext)
        let chatgpt = options.engine == .chatgpt
        let parse: (String) -> [ClaudeEvent] = chatgpt ? CodexStreamParser.parse(line:) : ClaudeStreamParser.parse(line:)
        let aiName = options.engine.displayName
        if chatgpt {
            p.arguments = CodexStreamParser.arguments(systemPrompt: system, model: options.model, extraDirs: options.extraDirs,
                                                      fullAccess: options.fullAccess, web: options.web, resume: resume)
        } else {
            var args = ["-p", "--output-format", "stream-json", "--verbose", "--include-partial-messages",
                        "--append-system-prompt", system]
            if let mcp = options.mcpConfig { args += ["--mcp-config", mcp] }
            for dir in options.extraDirs { args += ["--add-dir", dir] }
            if !options.model.isEmpty { args += ["--model", options.model] }
            if options.fullAccess {
                args += ["--dangerously-skip-permissions"]
            } else if !options.allowedTools.isEmpty {
                args += ["--allowedTools", options.allowedTools]
            }
            if let resume { args += ["--resume", resume] }
            p.arguments = args
        }
        let dir = (options.workDir as NSString).expandingTildeInPath
        p.currentDirectoryURL = URL(fileURLWithPath: FileManager.default.fileExists(atPath: dir) ? dir : NSHomeDirectory())
        p.environment = Self.environment()

        let stdin = Pipe(), stdout = Pipe(), stderr = Pipe()
        p.standardInput = stdin
        p.standardOutput = stdout
        p.standardError = stderr

        var buffer = Data()
        var gotResult = false
        var errText = Data()
        let lock = NSLock()

        stdout.fileHandleForReading.readabilityHandler = { [weak self] h in
            let chunk = h.availableData
            guard !chunk.isEmpty else { return }
            lock.lock()
            buffer.append(chunk)
            var lines: [String] = []
            while let nl = buffer.firstIndex(of: 0x0A) {
                let lineData = buffer[buffer.startIndex..<nl]
                buffer.removeSubrange(buffer.startIndex...nl)
                if let line = String(data: lineData, encoding: .utf8) { lines.append(line) }
            }
            lock.unlock()
            let events = lines.flatMap(parse)
            guard !events.isEmpty else { return }
            DispatchQueue.main.async {
                for e in events {
                    switch e {
                    case .sessionStarted(let id): self?.sessionId = id
                    case .result(_, let id, _):
                        gotResult = true
                        if let id { self?.sessionId = id }
                    default: break
                    }
                    onEvent(e)
                }
            }
        }
        stderr.fileHandleForReading.readabilityHandler = { h in
            let chunk = h.availableData
            lock.lock(); errText.append(chunk); lock.unlock()
        }

        // Sicherheitsnetz: nach 5 Minuten abbrechen.
        let timeout = DispatchWorkItem { [weak p] in p?.terminate() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 300, execute: timeout)

        p.terminationHandler = { [weak self] proc in
            timeout.cancel()
            stdout.fileHandleForReading.readabilityHandler = nil
            stderr.fileHandleForReading.readabilityHandler = nil
            // Rest der Ausgabe noch einlesen.
            let rest = stdout.fileHandleForReading.readDataToEndOfFile()
            lock.lock()
            buffer.append(rest)
            let tail = String(data: buffer, encoding: .utf8) ?? ""
            let err = String(data: errText, encoding: .utf8) ?? ""
            lock.unlock()
            let tailEvents = tail.split(separator: "\n").flatMap { parse(String($0)) }
            let status = proc.terminationStatus
            let reason = proc.terminationReason
            DispatchQueue.main.async {
                guard let self else { return }
                for e in tailEvents {
                    if case .result(_, let id, _) = e { gotResult = true; if let id { self.sessionId = id } }
                    onEvent(e)
                }
                self.process = nil
                if gotResult { onFinish(nil); return }
                // Gespräch abgelaufen/unbekannt → einmal ohne --resume neu versuchen.
                if resume != nil && status != 0 && reason == .exit {
                    self.sessionId = nil
                    self.run(prompt, options: options, resume: nil, onEvent: onEvent, onFinish: onFinish)
                    return
                }
                let msg = err.trimmingCharacters(in: .whitespacesAndNewlines)
                onFinish(msg.isEmpty ? "\(aiName) wurde ohne Antwort beendet (Status \(status))." : String(msg.prefix(300)))
            }
        }

        do {
            try p.run()
        } catch {
            timeout.cancel()
            onFinish("\(aiName) konnte nicht gestartet werden: \(error.localizedDescription)")
            return
        }
        process = p
        if let data = prompt.data(using: .utf8) {
            stdin.fileHandleForWriting.write(data)
        }
        try? stdin.fileHandleForWriting.close()
    }

    // MARK: - Umgebung & Suche

    static func environment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        // Variablen einer umgebenden Claude-Code-Sitzung nicht vererben.
        for key in env.keys where key.hasPrefix("CLAUDE") || key == "ANTHROPIC_BASE_URL" {
            env.removeValue(forKey: key)
        }
        let home = NSHomeDirectory()
        let extra = ["\(home)/.local/bin", "\(home)/.claude/local", "/opt/homebrew/bin", "/usr/local/bin",
                     "\(home)/.npm-global/bin", "\(home)/.bun/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        let current = (env["PATH"] ?? "").split(separator: ":").map(String.init)
        env["PATH"] = (current + extra.filter { !current.contains($0) }).joined(separator: ":")
        env["HOME"] = home
        return env
    }

    /// Sucht OpenAIs Codex-CLI (für ChatGPT): eigener Pfad (aus Agent Studio) → übliche Installationsorte → Codex-App.
    static func locateCodex(custom: String) -> String? {
        let fm = FileManager.default
        let home = NSHomeDirectory()
        let customPath = (custom as NSString).expandingTildeInPath
        if !customPath.isEmpty, fm.isExecutableFile(atPath: customPath) { return customPath }
        let candidates = ["\(home)/.local/bin/codex", "/opt/homebrew/bin/codex", "/usr/local/bin/codex",
                          "\(home)/.npm-global/bin/codex", "\(home)/.bun/bin/codex",
                          "/Applications/Codex.app/Contents/Resources/codex"]
        return candidates.first(where: fm.isExecutableFile(atPath:))
    }

    /// Welche KI Pavi jetzt nimmt und wo ihr Programm liegt: die in Agent Studio eingestellte, wenn sie da ist, sonst
    /// die andere. Das Modell aus Agent Studio gilt, wenn dort eins gewählt ist, sonst Pavis eigenes (nur Claude).
    static func pick(claudePath: String, claudeModel: String) -> (engine: PaviEngine, executable: String, model: String)? {
        let ai = PaviAISettings.load()
        let claude = locate(custom: claudePath.isEmpty ? ai.claude : claudePath)
        let codex = locateCodex(custom: ai.codex)
        switch PaviEngine.pick(wantsChatGPT: ai.wantsChatGPT, claude: claude != nil, codex: codex != nil) {
        case .chatgpt?: return (.chatgpt, codex!, ai.chatgptModel)
        case .claude?: return (.claude, claude!, ai.claudeModel.isEmpty ? claudeModel : ai.claudeModel)
        case nil: return nil
        }
    }

    /// Sucht die Claude-Code-CLI: eigener Pfad → übliche Installationsorte → von der Claude-Desktop-App mitgelieferte Version.
    static func locate(custom: String) -> String? {
        let fm = FileManager.default
        let home = NSHomeDirectory()
        let customPath = (custom as NSString).expandingTildeInPath
        if !customPath.isEmpty, fm.isExecutableFile(atPath: customPath) { return customPath }

        let candidates = ["\(home)/.local/bin/claude", "\(home)/.claude/local/claude", "/opt/homebrew/bin/claude",
                          "/usr/local/bin/claude", "\(home)/.npm-global/bin/claude", "\(home)/.bun/bin/claude"]
        if let hit = candidates.first(where: fm.isExecutableFile(atPath:)) { return hit }

        // Claude-Desktop-App: …/Claude/claude-code/<version>/<hash>/claude.app/Contents/MacOS/claude
        let base = "\(home)/Library/Application Support/Claude"
        var found: [(String, Date)] = []
        for root in ["\(base)/claude-code", "\(base)/claude-code-fixed"] {
            guard let enumerator = fm.enumerator(atPath: root) else { continue }
            while let rel = enumerator.nextObject() as? String {
                if enumerator.level > 4 { enumerator.skipDescendants(); continue }
                if rel.hasSuffix("claude.app") {
                    enumerator.skipDescendants()
                    let bin = "\(root)/\(rel)/Contents/MacOS/claude"
                    if fm.isExecutableFile(atPath: bin) {
                        let date = (try? fm.attributesOfItem(atPath: bin)[.modificationDate] as? Date) ?? .distantPast
                        found.append((bin, date))
                    }
                }
            }
        }
        return found.max(by: { $0.1 < $1.1 })?.0
    }
}
