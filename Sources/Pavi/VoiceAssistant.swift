import AppKit
import PaviCore

enum VoiceState: Equatable {
    case off        // Weckwort aus
    case waiting    // hört auf „Hey Pavi“
    case listening  // nimmt ein Kommando auf
    case thinking   // Claude arbeitet
    case speaking   // antwortet

    var label: String {
        switch self {
        case .off: "Assistent aus"
        case .waiting: "Sag „Hey Pavi“"
        case .listening: "Ich höre zu …"
        case .thinking: "Denke nach …"
        case .speaking: "Spreche …"
        }
    }
}

/// Ablauf: Weckwort → Kommando aufnehmen → lokal ausführen oder an Claude Code → Antwort vorlesen → wieder warten.
final class VoiceAssistant: ObservableObject {
    @Published private(set) var state: VoiceState = .off
    @Published private(set) var transcript = ""
    @Published private(set) var response = ""
    @Published private(set) var activity = ""
    @Published var errorMessage: String?
    /// Was die Erkennung im Wartemodus zuletzt gehört hat (zur Fehlersuche im HUD).
    @Published private(set) var heardWhileWaiting = ""

    /// Vom AppDelegate gesetzt.
    var onGestures: ((Bool) -> Void)?
    var onVoiceEnabled: ((Bool) -> Void)?
    var onPreview: ((Bool) -> Void)?

    private let settings: AppSettings
    private let listener = SpeechListener()
    private let speaker = Speaker()
    private let claude = ClaudeRunner()
    private var matcher = WakeWordMatcher()

    private enum Mode { case wake, command(direct: Bool) }
    private var mode: Mode = .wake
    private var wakeEnabled = false
    private var authorized = false
    private var commandText = ""
    /// Setzt die Abschnitte der Erkennung über Sprechpausen hinweg zusammen.
    private var heardSoFar = TranscriptAccumulator()
    private var listenStart = Date()
    private var lastChange = Date()
    private var tick: Timer?
    private var wakeRestart: Timer?
    private var claudeDone = true
    private var spokeSomething = false

    init(settings: AppSettings) {
        self.settings = settings
        listener.onText = { [weak self] in self?.heard($0) }
        listener.onEnded = { [weak self] error in self?.recognitionEnded(error) }
        speaker.onIdle = { [weak self] in self?.speakerIdle() }
    }

    // MARK: - Steuerung von außen

    /// Weckwort-Modus an/aus (aus Einstellungen + Berechtigungen).
    func configure(wakeEnabled: Bool, authorized: Bool) {
        matcher = WakeWordMatcher(extraPhrases: settings.wakeWords)
        listener.contextualStrings = WakeWordMatcher.contextualStrings + settings.wakeWords
        speaker.rate = Float(settings.speechRate)
        speaker.voiceIdentifier = settings.voiceIdentifier
        let changed = wakeEnabled != self.wakeEnabled || authorized != self.authorized
        self.wakeEnabled = wakeEnabled
        self.authorized = authorized
        guard changed else { return }
        if state == .waiting || state == .off { goIdle() }
    }

    /// Geste 🤙 oder Tastenkürzel: sofort zuhören (oder Sprechen unterbrechen).
    func activate() {
        guard authorized else {
            errorMessage = "Mikrofon/Spracherkennung nicht erlaubt – siehe Einstellungen."
            NSSound(named: "Basso")?.play()
            return
        }
        switch state {
        case .speaking:
            speaker.stop()
            if claudeDone { startCommand(direct: true) } else { state = .thinking }
        case .listening:
            finishCommand()
        case .thinking:
            NSSound(named: "Funk")?.play()
        case .off, .waiting:
            startCommand(direct: true)
        }
    }

    func newConversation() {
        claude.reset()
        response = ""
    }

    func stopEverything() {
        claude.cancel()
        speaker.stop()
        claudeDone = true
        goIdle()
    }

    // MARK: - Zuhören

    private func goIdle() {
        tick?.invalidate(); tick = nil
        wakeRestart?.invalidate(); wakeRestart = nil
        commandText = ""
        mode = .wake
        guard wakeEnabled && authorized else {
            listener.stop()
            state = .off
            return
        }
        do {
            try listener.start()
            heardSoFar.reset()
            state = .waiting
            errorMessage = nil
            // Lange Erkennungen regelmäßig neu starten (Zeitlimits, wachsendes Transkript).
            wakeRestart = Timer.scheduledTimer(withTimeInterval: 50, repeats: false) { [weak self] _ in
                guard let self, case .wake = self.mode, self.state == .waiting else { return }
                self.goIdle()
            }
        } catch {
            listener.stop()
            state = .off
            errorMessage = error.localizedDescription
            // Später erneut versuchen (z. B. wenn die Erkennung kurz nicht verfügbar war).
            wakeRestart = Timer.scheduledTimer(withTimeInterval: 5, repeats: false) { [weak self] _ in self?.goIdle() }
        }
    }

    private func startCommand(direct: Bool) {
        wakeRestart?.invalidate(); wakeRestart = nil
        mode = .command(direct: direct)
        commandText = ""
        transcript = ""
        activity = ""
        listenStart = Date()
        lastChange = Date()
        if direct || !listener.isRunning {
            do {
                try listener.start()
                heardSoFar.reset()
                mode = .command(direct: true)
            } catch {
                errorMessage = error.localizedDescription
                NSSound(named: "Basso")?.play()
                goIdle()
                return
            }
        }
        NSSound(named: "Tink")?.play()
        state = .listening
        tick?.invalidate()
        tick = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in self?.checkSilence() }
    }

    private func heard(_ latest: String) {
        heardSoFar.update(latest)
        let text = heardSoFar.text
        switch mode {
        case .wake:
            heardWhileWaiting = String(text.suffix(80))
            if let cmd = matcher.command(in: text) {
                startCommand(direct: false)
                commandText = cmd
                transcript = cmd
                lastChange = Date()
            }
        case .command(let direct):
            let cmd = direct ? text : (matcher.command(in: text) ?? commandText)
            if cmd != commandText {
                commandText = cmd
                transcript = cmd
                lastChange = Date()
            }
        }
    }

    private func checkSilence() {
        guard case .command = mode else { return }
        let now = Date()
        let hasText = !commandText.trimmingCharacters(in: .whitespaces).isEmpty
        if hasText && now.timeIntervalSince(lastChange) > settings.silenceTimeout {
            finishCommand()
        } else if !hasText && now.timeIntervalSince(listenStart) > 7 {
            transcript = ""
            goIdle()
        } else if now.timeIntervalSince(listenStart) > 45 {
            finishCommand()
        }
    }

    private func recognitionEnded(_ error: Error?) {
        switch mode {
        case .wake:
            // Erkennung ist von selbst ausgelaufen → kurz warten, neu starten.
            guard state == .waiting else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                guard let self, case .wake = self.mode, self.state == .waiting else { return }
                self.goIdle()
            }
        case .command:
            let hasText = !commandText.trimmingCharacters(in: .whitespaces).isEmpty
            if hasText {
                finishCommand()
            } else if Date().timeIntervalSince(listenStart) < 7 {
                // Erkennung hat in der Pause nach „Hey Pavi“ aufgehört → weiter zuhören, Bisheriges behalten.
                heardSoFar.commitSegment()
                do { try listener.start() } catch { goIdle() }
            } else {
                goIdle()
            }
        }
    }

    private func finishCommand() {
        tick?.invalidate(); tick = nil
        listener.stop()
        let text = commandText.trimmingCharacters(in: .whitespacesAndNewlines)
        mode = .wake
        guard !text.isEmpty else { goIdle(); return }
        transcript = text
        NSSound(named: "Pop")?.play()
        handle(CommandParser.parse(text))
    }

    // MARK: - Ausführen

    private func handle(_ command: LocalCommand) {
        switch command {
        case .stop:
            stopEverything()
        case .newConversation:
            newConversation()
            reply("Okay\(n), wir fangen neu an.")
        case .gestures(let on):
            onGestures?(on)
            reply(on ? "Gestensteuerung ist an\(n)." : "Gestensteuerung ist aus\(n).")
        case .voice(let on):
            onVoiceEnabled?(on)
            reply(on ? "Ich höre wieder auf Hey Pavi\(n)."
                     : "Alles klar\(n). Ich höre nicht mehr auf Hey Pavi. Hol mich mit der Telefon-Geste oder Control Option Leertaste zurück.")
        case .preview(let on):
            onPreview?(on)
            reply(on ? "Kamerabild ist wieder da\(n)." : "Kamerabild ist minimiert\(n).")
        case .allFeatures(let on):
            onGestures?(on)
            onVoiceEnabled?(on)
            reply(on ? "Gesten und Spracherkennung sind an\(n)."
                     : "Gesten und Spracherkennung sind aus\(n). Mit Control Option Leertaste kannst du mich zurückholen.")
        case .openApp(let name):
            if let url = AppFinder.find(name) {
                NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
                reply("Ich öffne \(AppFinder.displayName(url))\(n).")
            } else {
                askClaude(transcript)
            }
        case .type(let text):
            goIdle()
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) { SystemInput.type(text) }
        case .key(let name):
            goIdle()
            if let code = KeyNames.code(for: name) { SystemInput.keyTap(code) }
        case .ask(let text):
            askClaude(text)
        }
    }

    /// Lokale, kurze Antwort.
    /// ", Jamie" – zum Anhängen an Sätze (leer, wenn kein Name eingetragen ist).
    private var n: String { settings.trimmedName.isEmpty ? "" : ", \(settings.trimmedName)" }

    private func reply(_ text: String) {
        response = text
        claudeDone = true
        state = .speaking
        speaker.say(text)
    }

    private func askClaude(_ text: String) {
        guard let exe = ClaudeRunner.locate(custom: settings.claudePath) else {
            errorMessage = ClaudeRunner.RunnerError.notFound.localizedDescription
            reply("Ich finde Claude Code nicht\(n). Bitte trag den Pfad in den Einstellungen ein.")
            return
        }
        state = .thinking
        response = ""
        activity = ""
        claudeDone = false
        spokeSomething = false
        let opts = ClaudeRunner.Options(executable: exe, model: settings.claudeModel, workDir: settings.claudeWorkDir,
                                        allowedTools: settings.claudeAllowedTools, fullAccess: settings.claudeFullAccess,
                                        userName: settings.trimmedName)
        claude.ask(text, options: opts, onEvent: { [weak self] event in
            guard let self else { return }
            switch event {
            case .assistantText(let s):
                let clean = SpeechText.clean(s)
                self.response += (self.response.isEmpty ? "" : "\n") + clean
                self.spokeSomething = true
                self.state = .speaking
                self.speaker.say(clean)
            case .toolUse(let name):
                self.activity = "Benutzt \(name) …"
            case .result(let text, _, let isError):
                self.activity = ""
                if isError {
                    self.response = text
                    self.state = .speaking
                    self.speaker.say("Da ist etwas schiefgelaufen\(self.n).")
                } else if !self.spokeSomething && !text.isEmpty {
                    let clean = SpeechText.clean(text)
                    self.response = clean
                    self.state = .speaking
                    self.speaker.say(clean)
                }
            case .sessionStarted:
                break
            }
        }, onFinish: { [weak self] error in
            guard let self else { return }
            self.claudeDone = true
            self.activity = ""
            if let error {
                self.errorMessage = error
                self.response = error
                self.state = .speaking
                self.speaker.say("Tut mir leid\(self.n), Claude Code hat nicht geantwortet.")
            } else if !self.speaker.isSpeaking {
                self.goIdle()
            }
        })
    }

    private func speakerIdle() {
        guard state == .speaking else { return }
        if claudeDone {
            goIdle()
        } else {
            state = .thinking
        }
    }
}

/// Findet installierte Apps anhand ihres (auch deutschen) Namens.
enum AppFinder {
    static func find(_ query: String) -> URL? {
        let q = query.lowercased().trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return nil }
        let fm = FileManager.default
        let dirs = ["/Applications", "/Applications/Utilities", "/System/Applications", "/System/Applications/Utilities",
                    "\(NSHomeDirectory())/Applications", "/System/Library/CoreServices/Applications"]
        var apps: [(url: URL, names: [String])] = []
        for dir in dirs {
            guard let items = try? fm.contentsOfDirectory(atPath: dir) else { continue }
            for item in items where item.hasSuffix(".app") {
                let path = "\(dir)/\(item)"
                let file = String(item.dropLast(4)).lowercased()
                let display = fm.displayName(atPath: path).replacingOccurrences(of: ".app", with: "").lowercased()
                apps.append((URL(fileURLWithPath: path), [file, display]))
            }
        }
        if let exact = apps.first(where: { $0.names.contains(q) }) { return exact.url }
        if let prefix = apps.first(where: { $0.names.contains { $0.hasPrefix(q) } }) { return prefix.url }
        if q.count >= 4, let part = apps.first(where: { $0.names.contains { $0.contains(q) } }) { return part.url }
        return nil
    }

    static func displayName(_ url: URL) -> String {
        FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }
}
