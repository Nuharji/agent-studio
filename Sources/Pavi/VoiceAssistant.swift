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
    var onCalibrate: (() -> Void)?

    private let settings: AppSettings
    private let listener = SpeechListener()
    private let speaker = Speaker()
    private let claude = ClaudeRunner()
    private var matcher = WakeWordMatcher()

    /// wake: wartet auf „Hey Pavi“ · command: nimmt ein Kommando auf ·
    /// bargeIn: hört während Pavi denkt/spricht auf „Stopp“ oder „Hey Pavi …“ · busy: ignoriert alles
    private enum Mode { case wake, command(direct: Bool), bargeIn, busy }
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
    /// Alles, was Pavi in der laufenden Antwort gesagt hat – zum Herausfiltern des eigenen Echos.
    private var spokenText = ""
    /// Zerlegt Claudes Text, während er noch geschrieben wird, in fertige Sätze.
    private var streamer = SentenceStreamer()
    private var gotDeltas = false
    /// Zählt Claude-Anfragen hoch, damit Rückmeldungen abgebrochener Anfragen ignoriert werden.
    private var askGeneration = 0

    init(settings: AppSettings) {
        self.settings = settings
        listener.onText = { [weak self] in self?.heard($0) }
        listener.onEnded = { [weak self] error in self?.recognitionEnded(error) }
        speaker.onIdle = { [weak self] in self?.speakerIdle() }
    }

    // MARK: - Steuerung von außen

    /// Weckwort-Modus an/aus (aus Einstellungen + Berechtigungen).
    func configure(wakeEnabled: Bool, authorized: Bool) {
        matcher = settings.wakeMatcher
        listener.contextualStrings = matcher.contextualStrings
        // Ohne aktives Schlüsselwort gibt es nichts, worauf Pavi warten könnte.
        let wakeEnabled = wakeEnabled && !matcher.isEmpty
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
        cancelClaude()
        speaker.stop()
        goIdle()
    }

    private func cancelClaude() {
        askGeneration += 1
        claude.cancel()
        claudeDone = true
        activity = ""
    }

    /// Spricht und merkt sich den Text (für die Echo-Erkennung beim Unterbrechen).
    private func speak(_ text: String) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        spokenText += " " + text
        spokeSomething = true
        state = .speaking
        speaker.say(text)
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
        case .bargeIn:
            heardWhileWaiting = String(text.suffix(80))
            switch InterruptDetector.check(heard: text, speaking: spokenText, matcher: matcher) {
            case .stop?:
                NSSound(named: "Pop")?.play()
                stopEverything()
            case .command(let cmd)?:
                speaker.stop()
                cancelClaude()
                startCommand(direct: false)
                commandText = cmd
                transcript = cmd
                lastChange = Date()
            case nil:
                break
            }
        case .busy:
            break
        }
    }

    /// Während Pavi denkt oder spricht weiter zuhören, um unterbrechen zu können.
    private func startBargeIn() {
        guard settings.bargeIn, authorized else { listener.stop(); mode = .busy; return }
        if case .bargeIn = mode, listener.isRunning { return }
        mode = .bargeIn
        heardSoFar.reset()
        do { try listener.start() } catch { mode = .busy; return }
        wakeRestart?.invalidate()
        // Erkennung regelmäßig frisch starten, damit altes Echo nicht stehen bleibt.
        wakeRestart = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            guard let self, case .bargeIn = self.mode else { return }
            self.heardSoFar.reset()
            try? self.listener.start()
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
        case .bargeIn:
            guard state == .thinking || state == .speaking else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                guard let self, case .bargeIn = self.mode, self.state == .thinking || self.state == .speaking else { return }
                self.heardSoFar.reset()
                try? self.listener.start()
            }
        case .busy:
            break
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
        // Mikrofon bleibt für das Unterbrechen an, Eingaben werden bis dahin ignoriert.
        if !settings.bargeIn { listener.stop() }
        let text = commandText.trimmingCharacters(in: .whitespacesAndNewlines)
        mode = .busy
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
            let wake = settings.wakeExample
            reply(on ? "Ich höre wieder auf \(wake)\(n)."
                     : "Alles klar\(n). Ich höre nicht mehr auf \(wake). Hol mich mit der Telefon-Geste oder Control Option Leertaste zurück.")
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
        case .calibrate:
            goIdle()
            onCalibrate?()
        case .ask(let text):
            if ScreenIntent.refersToScreen(text) {
                askAboutScreen(text)
            } else {
                askClaude(text)
            }
        }
    }

    /// Lokale, kurze Antwort.
    /// ", Jamie" – zum Anhängen an Sätze (leer, wenn kein Name eingetragen ist).
    private var n: String { settings.trimmedName.isEmpty ? "" : ", \(settings.trimmedName)" }

    private func reply(_ text: String) {
        response = text
        spokenText = ""
        claudeDone = true
        speak(text)
        startBargeIn()
    }

    /// „Was steht hier?“ – Bildschirmfoto machen und Claude mitgeben.
    private func askAboutScreen(_ text: String) {
        guard ScreenCapture.hasPermission else {
            ScreenCapture.requestPermission()
            reply("Dafür brauche ich die Berechtigung Bildschirmaufnahme\(n). Erlaube Pavi in den Systemeinstellungen unter Datenschutz, Bildschirm- und Audioaufnahme, und starte Pavi danach neu.")
            return
        }
        state = .thinking
        activity = "Schaue auf den Bildschirm …"
        let gen = askGeneration
        ScreenCapture.captureScreenUnderMouse { [weak self] result in
            guard let self, gen == self.askGeneration else { return }
            switch result {
            case .success(let url):
                let prompt = """
                \(text)

                [Pavi hat dafür gerade ein Bildschirmfoto vom Bildschirm des Nutzers gemacht: \(url.path)
                Sieh es dir mit dem Read-Werkzeug an und beziehe deine Antwort darauf. Erwähne den Dateipfad nicht.]
                """
                self.askClaude(prompt, extraDir: url.deletingLastPathComponent().path)
            case .failure(let error):
                self.errorMessage = error.localizedDescription
                self.reply("Ich konnte kein Bildschirmfoto machen\(self.n).")
            }
        }
    }

    private func askClaude(_ text: String, extraDir: String? = nil) {
        guard let exe = ClaudeRunner.locate(custom: settings.claudePath) else {
            errorMessage = ClaudeRunner.RunnerError.notFound.localizedDescription
            reply("Ich finde Claude Code nicht\(n). Bitte trag den Pfad in den Einstellungen ein.")
            return
        }
        askGeneration += 1
        let gen = askGeneration
        state = .thinking
        response = ""
        activity = ""
        claudeDone = false
        spokeSomething = false
        spokenText = ""
        streamer = SentenceStreamer()
        gotDeltas = false
        startBargeIn()
        var tools = settings.claudeAllowedTools
        if extraDir != nil && !tools.split(separator: ",").contains(where: { $0.trimmingCharacters(in: .whitespaces) == "Read" }) {
            tools += tools.isEmpty ? "Read" : ",Read"
        }
        var opts = ClaudeRunner.Options(executable: exe, model: settings.claudeModel, workDir: settings.claudeWorkDir,
                                        allowedTools: tools, fullAccess: settings.claudeFullAccess,
                                        userName: settings.trimmedName)
        if let extraDir { opts.extraDirs = [extraDir] }
        claude.ask(text, options: opts, onEvent: { [weak self] event in
            guard let self, gen == self.askGeneration else { return }
            switch event {
            case .textDelta(let s):
                // Satz für Satz vorlesen, während Claude noch schreibt.
                self.gotDeltas = true
                self.response += s
                for sentence in self.streamer.append(s) { self.speak(SpeechText.clean(sentence)) }
            case .blockEnd:
                if let rest = self.streamer.flush() { self.speak(SpeechText.clean(rest)) }
                if !self.response.isEmpty && !self.response.hasSuffix("\n") { self.response += "\n" }
            case .assistantText(let s):
                // Nur nötig, falls keine Teilstücke kamen (ältere Claude-Code-Versionen).
                guard !self.gotDeltas else { break }
                let clean = SpeechText.clean(s)
                self.response += (self.response.isEmpty ? "" : "\n") + clean
                self.speak(clean)
            case .toolUse(let name):
                self.activity = "Benutzt \(name) …"
            case .result(let text, _, let isError):
                self.activity = ""
                if let rest = self.streamer.flush() { self.speak(SpeechText.clean(rest)) }
                if isError {
                    self.response = text
                    self.speak("Da ist etwas schiefgelaufen\(self.n).")
                } else if !self.spokeSomething && !text.isEmpty {
                    let clean = SpeechText.clean(text)
                    self.response = clean
                    self.speak(clean)
                }
                self.response = self.response.trimmingCharacters(in: .whitespacesAndNewlines)
            case .sessionStarted:
                break
            }
        }, onFinish: { [weak self] error in
            guard let self, gen == self.askGeneration else { return }
            self.claudeDone = true
            self.activity = ""
            if let error {
                self.errorMessage = error
                self.response = error
                self.speak("Tut mir leid\(self.n), Claude Code hat nicht geantwortet.")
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
