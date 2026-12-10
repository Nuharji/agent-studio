import AppKit
import Network
import PaviCore

/// Lädt Plugins (mitgelieferte im App-Bundle und eigene aus `~/Library/Application Support/Pavi/Plugins`),
/// merkt sich die App im Vordergrund und führt Plugin-Befehle aus.
final class PluginManager: ObservableObject {
    static let shared = PluginManager()

    struct Loaded: Identifiable {
        var manifest: PluginManifest
        var dir: URL
        var builtIn: Bool
        var id: String { manifest.id }
    }

    @Published private(set) var plugins: [Loaded] = []
    @Published private(set) var loadErrors: [String] = []
    /// Die App im Vordergrund (ohne Pavi selbst).
    @Published private(set) var frontmost: String?
    @Published var disabled: Set<String> {
        didSet {
            UserDefaults.standard.set(Array(disabled), forKey: "disabledPlugins")
            updateGestureKeys()
        }
    }

    static var userDir: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Pavi/Plugins", isDirectory: true)
    }

    static var bundledDir: URL? { Bundle.main.resourceURL?.appendingPathComponent("Plugins", isDirectory: true) }

    /// Pfad zum Pavi-Programm (für `--bridge` aus Claudes Shell).
    static var cliPath: String { Bundle.main.executablePath ?? "Pavi" }

    private init() {
        disabled = Set(UserDefaults.standard.stringArray(forKey: "disabledPlugins") ?? [])
        frontmost = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        reload()
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let id = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            guard let self, id != Bundle.main.bundleIdentifier else { return }
            self.frontmost = id
            self.updateGestureKeys()
        }
    }

    // MARK: - Laden

    func reload() {
        var byID: [String: Loaded] = [:]
        var errors: [String] = []
        try? FileManager.default.createDirectory(at: Self.userDir, withIntermediateDirectories: true)
        for (base, builtIn) in [(Self.bundledDir, true), (Self.userDir, false)] {
            guard let base, let dirs = try? FileManager.default.contentsOfDirectory(
                at: base, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { continue }
            for dir in dirs.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                let file = dir.appendingPathComponent("plugin.json")
                guard let data = try? Data(contentsOf: file) else { continue }
                do {
                    let m = try JSONDecoder().decode(PluginManifest.self, from: data)
                    byID[m.id] = Loaded(manifest: m, dir: dir, builtIn: builtIn)   // eigene ersetzen mitgelieferte
                } catch {
                    errors.append("\(dir.lastPathComponent)/plugin.json: \(Self.describe(error))")
                }
            }
        }
        plugins = byID.values.sorted { $0.manifest.name.localizedCaseInsensitiveCompare($1.manifest.name) == .orderedAscending }
        loadErrors = errors
        updateGestureKeys()
    }

    private static func describe(_ error: Error) -> String {
        switch error {
        case DecodingError.keyNotFound(let key, _): return "Feld „\(key.stringValue)“ fehlt"
        case DecodingError.typeMismatch(_, let c), DecodingError.valueNotFound(_, let c):
            return "falscher Wert bei „\(c.codingPath.map(\.stringValue).joined(separator: "."))“"
        case DecodingError.dataCorrupted: return "kein gültiges JSON"
        default: return error.localizedDescription
        }
    }

    // MARK: - Aktive Plugins

    var enabled: [Loaded] { plugins.filter { !disabled.contains($0.id) } }

    /// Plugins, die gerade gelten (für die App vorne oder global).
    var active: [Loaded] { enabled.filter { $0.manifest.applies(to: frontmost) } }

    /// Das App-Plugin für die App im Vordergrund (für die Anzeige).
    var activePlugin: PluginManifest? { active.first { !$0.manifest.apps.isEmpty }?.manifest }

    func match(_ text: String) -> (PluginMatcher.Match, Loaded)? {
        guard let m = PluginMatcher.match(text, plugins: enabled.map(\.manifest), frontmost: frontmost),
              let p = plugins.first(where: { $0.id == m.pluginID }) else { return nil }
        return (m, p)
    }

    private func fill(_ s: String, _ p: Loaded) -> String {
        s.replacingOccurrences(of: "{pluginDir}", with: p.dir.path)
            .replacingOccurrences(of: "{paviCLI}", with: Self.cliPath)
    }

    /// Text für Claudes Systemanweisung (nur Plugins, die gerade gelten).
    func claudeContext() -> String? {
        let parts = active.compactMap { p in p.manifest.claudeContext.map { "[\(p.manifest.name)] " + fill($0, p) } }
        return parts.isEmpty ? nil : parts.joined(separator: "\n")
    }

    /// Zusätzliche Werkzeuge für Claude.
    func claudeTools() -> [String] {
        active.flatMap { p in
            (p.manifest.claudeTools ?? []).map { fill($0, p) }
                + (p.manifest.mcpServers ?? [:]).keys.map { "mcp__\($0)" }
        }
    }

    /// Schreibt eine MCP-Konfiguration für die aktiven Plugins (oder nil, wenn keins welche hat).
    func mcpConfigPath() -> String? {
        var servers: [String: Any] = [:]
        for p in active {
            for (name, s) in p.manifest.mcpServers ?? [:] {
                var entry: [String: Any] = ["command": fill(s.command, p), "args": (s.args ?? []).map { fill($0, p) }]
                if let env = s.env { entry["env"] = env }
                servers[name] = entry
            }
        }
        guard !servers.isEmpty,
              let data = try? JSONSerialization.data(withJSONObject: ["mcpServers": servers], options: [.prettyPrinted]) else { return nil }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("pavi-mcp.json")
        return (try? data.write(to: url)) != nil ? url.path : nil
    }

    // MARK: - Gesten-Tasten

    private nonisolated(unsafe) static var gestureKeys: [String: String] = [:]
    private static let lock = NSLock()

    private func updateGestureKeys() {
        var keys: [String: String] = [:]
        for p in active.reversed() { keys.merge(p.manifest.gestureKeys ?? [:]) { $1 } }
        Self.lock.lock()
        Self.gestureKeys = keys
        Self.lock.unlock()
    }

    /// Andere Taste für eine Geste in der App vorne (von der Gesten-Queue aus aufrufbar).
    static func gestureKey(for action: SystemAction) -> String? {
        let name: String = switch action {
        case .spaceLeft: "spaceLeft"
        case .spaceRight: "spaceRight"
        case .missionControl: "missionControl"
        case .zoomIn: "zoomIn"
        case .zoomOut: "zoomOut"
        }
        lock.lock()
        defer { lock.unlock() }
        return gestureKeys[name]
    }

    // MARK: - Ausführen

    /// Führt einen Plugin-Befehl aus. `done` bekommt eine Fehlermeldung oder nil (Main-Thread).
    func run(_ match: PluginMatcher.Match, in plugin: Loaded, done: @escaping (String?) -> Void) {
        let a = match.command.action.filled(match.values)
        if let keys = a.keys {
            guard let combos = KeyCombo.parseSequence(keys) else { return done("Unbekanntes Tastenkürzel „\(keys)“") }
            // Kurz warten, damit nichts mehr vom Sprechen „hängt“, dann nacheinander tippen.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                for c in combos { SystemInput.press(c) }
                done(nil)
            }
        } else if let text = a.text {
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.15) { SystemInput.type(text) }
            done(nil)
        } else if let url = a.url.flatMap(URL.init(string:)) {
            NSWorkspace.shared.open(url)
            done(nil)
        } else if let shell = a.shell {
            Self.runProcess("/bin/zsh", ["-lc", shell], env: ["PAVI_PLUGIN_DIR": plugin.dir.path], done: done)
        } else if let script = a.applescript {
            Self.runProcess("/usr/bin/osascript", ["-e", script], env: [:], done: done)
        } else if let code = a.bridge {
            guard let port = plugin.manifest.bridgePort else { return done("Das Plugin hat keinen bridgePort.") }
            Bridge.send(code, port: port) { result in
                switch result {
                case .success: done(nil)
                case .failure(let e): done(e.localizedDescription)
                }
            }
        } else {
            done("Der Befehl hat keine Aktion.")
        }
    }

    private static func runProcess(_ exe: String, _ args: [String], env: [String: String], done: @escaping (String?) -> Void) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        p.environment = ProcessInfo.processInfo.environment.merging(env) { $1 }
        let err = Pipe()
        p.standardError = err
        p.standardOutput = FileHandle.nullDevice
        p.terminationHandler = { proc in
            let msg = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let ok = proc.terminationStatus == 0
            DispatchQueue.main.async { done(ok ? nil : (msg?.isEmpty == false ? msg : "Fehlercode \(proc.terminationStatus)")) }
        }
        do { try p.run() } catch { done(error.localizedDescription) }
    }
}

// MARK: - Brücke (z. B. Blender-Add-on)

/// Schickt Code an eine Brücke auf 127.0.0.1 und liest die Antwort.
/// Protokoll: eine JSON-Zeile `{"code": "…"}` hin, eine JSON-Zeile `{"ok": true, "output": "…"}` zurück.
enum Bridge {
    struct Failure: LocalizedError {
        var errorDescription: String?
    }

    static func send(_ code: String, port: Int, timeout: TimeInterval = 30,
                     completion: @escaping @Sendable (Result<String, Error>) -> Void) {
        guard let nwPort = NWEndpoint.Port(rawValue: UInt16(clamping: port)) else {
            return completion(.failure(Failure(errorDescription: "Ungültiger Port")))
        }
        let conn = NWConnection(host: "127.0.0.1", port: nwPort, using: .tcp)
        let queue = DispatchQueue(label: "pavi.bridge")
        let finished = Once()
        func finish(_ r: Result<String, Error>) {
            guard finished.claim() else { return }
            conn.cancel()
            DispatchQueue.main.async { completion(r) }
        }
        queue.asyncAfter(deadline: .now() + timeout) {
            finish(.failure(Failure(errorDescription: "Die Brücke antwortet nicht.")))
        }
        conn.stateUpdateHandler = { state in
            switch state {
            case .failed, .waiting:
                finish(.failure(Failure(errorDescription: "Keine Verbindung zur Brücke auf Port \(port) – ist das Add-on aktiv?")))
            case .ready:
                var payload = (try? JSONSerialization.data(withJSONObject: ["code": code])) ?? Data()
                payload.append(0x0A)
                conn.send(content: payload, completion: .contentProcessed { _ in })
                receive(conn, buffer: Data(), finish: finish)
            default: break
            }
        }
        conn.start(queue: queue)
    }

    private static func receive(_ conn: NWConnection, buffer: Data, finish: @escaping (Result<String, Error>) -> Void) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { data, _, isComplete, error in
            var buf = buffer
            if let data { buf.append(data) }
            if let nl = buf.firstIndex(of: 0x0A) ?? (isComplete || error != nil ? buf.endIndex : nil) {
                let line = buf[..<nl]
                guard let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else {
                    return finish(.failure(Failure(errorDescription: "Unverständliche Antwort der Brücke.")))
                }
                let output = obj["output"] as? String ?? ""
                if obj["ok"] as? Bool == true {
                    finish(.success(output))
                } else {
                    finish(.failure(Failure(errorDescription: (obj["error"] as? String) ?? "Fehler in der App")))
                }
            } else {
                receive(conn, buffer: buf, finish: finish)
            }
        }
    }

    /// Kleiner Schalter, damit nur das erste Ergebnis zählt.
    final class Once: @unchecked Sendable {
        private var done = false
        private let lock = NSLock()
        func claim() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if done { return false }
            done = true
            return true
        }
    }
}
