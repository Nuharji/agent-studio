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
    var onHUD: ((Bool) -> Void)?
    var onCalibrate: (() -> Void)?

    private let settings: AppSettings
    private let plugins = PluginManager.shared
    private let listener = SpeechListener()
    private let speaker = Speaker()
    private let claude = ClaudeRunner()
    private var matcher = WakeWordMatcher()
    let memory = MemoryStore()
    let history = HistoryStore()
    let timers = TimerCenter()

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
    /// Nach einer Antwort kurz ohne Weckwort weiter zuhören (Rückfrage).
    private var followUpMode = false
    /// Darf nach der laufenden Antwort eine Rückfrage kommen? (nicht nach „Spracherkennung aus“ o. ä.)
    private var allowFollowUp = true
    /// Frage, deren Antwort noch in den Verlauf muss.
    private var pendingQuestion: String?
    /// Timer-Meldungen, die warten, bis Pavi fertig gesprochen/zugehört hat.
    private var pendingAnnouncements: [String] = []
    /// Wie lange ohne Sprache gewartet wird, bevor das Zuhören endet.
    private var noSpeechTimeout: TimeInterval { followUpMode ? settings.followUpSeconds : 7 }

    init(settings: AppSettings) {
        self.settings = settings
        listener.onText = { [weak self] in self?.heard($0) }
        listener.onEnded = { [weak self] error in self?.recognitionEnded(error) }
        speaker.onIdle = { [weak self] in self?.speakerIdle() }
        timers.onFire = { [weak self] t in self?.timerFired(t) }
    }

    /// Text so behandeln, als wäre er gesprochen worden (z. B. „Nochmal fragen“ im Verlauf).
    func run(_ text: String) {
        guard state == .off || state == .waiting else { return }
        transcript = text
        pendingQuestion = text
        allowFollowUp = true
        mode = .busy
        handleText(text)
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
        speaker.pitch = Float(settings.speechPitch)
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
        commitHistory(interrupted: true)
        goIdle()
        speakPendingAnnouncements()
    }

    /// Frage + Antwort in den Verlauf schreiben.
    private func commitHistory(interrupted: Bool = false) {
        guard let q = pendingQuestion else { return }
        pendingQuestion = nil
        var answer = response.trimmingCharacters(in: .whitespacesAndNewlines)
        if interrupted { answer += answer.isEmpty ? "(abgebrochen)" : " … (abgebrochen)" }
        history.add(question: q, answer: answer)
    }

    /// Antwort ist fertig gesprochen: Verlauf, wartende Timer-Meldungen, dann Rückfrage oder wieder warten.
    private func answerDone() {
        commitHistory()
        if !pendingAnnouncements.isEmpty {
            speakPendingAnnouncements()
            return
        }
        if settings.followUp && allowFollowUp && authorized {
            allowFollowUp = false
            startCommand(direct: true, followUp: true)
        } else {
            goIdle()
        }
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
            announceLater()
            return
        }
        do {
            try listener.start()
            heardSoFar.reset()
            state = .waiting
            errorMessage = nil
            announceLater()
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

    /// Wartende Timer-Meldung sprechen, sobald Pavi wieder frei ist.
    private func announceLater() {
        guard !pendingAnnouncements.isEmpty else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self, self.state == .off || self.state == .waiting else { return }
            self.speakPendingAnnouncements()
        }
    }

    private func startCommand(direct: Bool, followUp: Bool = false) {
        wakeRestart?.invalidate(); wakeRestart = nil
        followUpMode = followUp
        mode = .command(direct: direct)
        commandText = ""
        transcript = ""
        activity = followUp ? "Noch etwas? Sprich einfach weiter …" : ""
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
        if followUp {
            // Leiser Hinweis: Pavi hört noch kurz zu.
            if let s = NSSound(named: "Tink")?.copy() as? NSSound { s.volume = 0.25; s.play() }
        } else {
            NSSound(named: "Tink")?.play()
        }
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
            // Auch direkt (Geste, Rückfrage) darf jemand „Hey Pavi, …“ sagen – das Weckwort gehört nicht zum Befehl.
            let cmd = direct ? (matcher.command(in: text) ?? text) : (matcher.command(in: text) ?? commandText)
            if cmd != commandText {
                commandText = cmd
                transcript = cmd
                lastChange = Date()
                if followUpMode && !cmd.isEmpty { activity = "" }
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
                commitHistory(interrupted: true)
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
        } else if !hasText && now.timeIntervalSince(listenStart) > noSpeechTimeout {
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
            } else if Date().timeIntervalSince(listenStart) < noSpeechTimeout {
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
        let wasFollowUp = followUpMode
        followUpMode = false
        guard !text.isEmpty else { goIdle(); return }
        // „Danke“, „Nein, das war’s“ nach einer Antwort → einfach fertig.
        if wasFollowUp && FollowUp.isDismissal(text) {
            transcript = ""
            activity = ""
            goIdle()
            return
        }
        transcript = text
        pendingQuestion = text
        allowFollowUp = true
        NSSound(named: "Pop")?.play()
        handleText(text)
    }

    private func handleText(_ text: String) {
        if let routine = RoutineMatcher.match(text, routines: settings.routines) {
            activity = "Routine „\(routine.name)“ …"
            askClaude("Führe jetzt meine Routine „\(routine.name)“ aus:\n\(routine.instructions)")
            return
        }
        if let (match, plugin) = plugins.match(text) {
            runPlugin(match, plugin)
            return
        }
        handle(CommandParser.parse(text))
    }

    // MARK: - Ausführen

    private func handle(_ command: LocalCommand) {
        switch command {
        case .stop:
            pendingQuestion = nil   // „Stopp“ selbst gehört nicht in den Verlauf
            stopEverything()
        case .newConversation:
            newConversation()
            reply("Okay\(n), wir fangen neu an.")
        case .gestures(let on):
            onGestures?(on)
            reply(on ? "Gestensteuerung ist an\(n)." : "Gestensteuerung ist aus\(n).")
        case .voice(let on):
            onVoiceEnabled?(on)
            allowFollowUp = on
            let wake = settings.wakeExample
            reply(on ? "Ich höre wieder auf \(wake)\(n)."
                     : "Alles klar\(n). Ich höre nicht mehr auf \(wake). Hol mich mit der Telefon-Geste oder Control Option Leertaste zurück.")
        case .preview(let on):
            onPreview?(on)
            reply(on ? "Kamerabild ist wieder da\(n)." : "Kamerabild ist minimiert\(n).")
        case .hud(let on):
            onHUD?(on)
            reply(on ? "Da bin ich wieder\(n)." : "HUD ist ausgeblendet\(n). Zurück holst du es mit Control Option A oder „HUD einblenden“.")
        case .allFeatures(let on):
            onGestures?(on)
            onVoiceEnabled?(on)
            allowFollowUp = on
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
            response = "(getippt)"
            commitHistory()
            goIdle()
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) { SystemInput.type(text) }
        case .key(let name):
            response = "(Taste gedrückt)"
            commitHistory()
            goIdle()
            if let code = KeyNames.code(for: name) { SystemInput.keyTap(code) }
        case .calibrate:
            response = "(Kalibrierung geöffnet)"
            commitHistory()
            goIdle()
            onCalibrate?()
        case .remember(let fact):
            memory.add(fact)
            reply("Okay\(n), hab ich mir gemerkt.")
        case .forget(let what):
            let removed = what.map { memory.remove(matching: $0) } ?? memory.removeLast()
            if removed != nil {
                reply("Okay\(n), das habe ich vergessen.")
            } else {
                reply(memory.facts.isEmpty ? "Ich habe mir noch nichts gemerkt\(n)." : "Dazu habe ich mir nichts gemerkt\(n).")
            }
        case .forgetAll:
            let count = memory.facts.count
            memory.removeAll()
            reply(count == 0 ? "Ich hatte mir noch nichts gemerkt\(n)."
                             : "Erledigt\(n). Ich habe alles vergessen, was ich mir über dich gemerkt hatte.")
        case .timer(let seconds, let label):
            timers.add(PaviTimer(label: label, end: Date().addingTimeInterval(TimeInterval(seconds)), duration: seconds, isAlarm: false))
            if let label {
                reply("Okay\(n), ich erinnere dich in \(TimeFormat.spoken(seconds)) an: \(label).")
            } else {
                reply("Timer läuft: \(TimeFormat.spoken(seconds))\(n).")
            }
        case .alarm(let time, let label):
            let date = time.nextDate(after: Date())
            timers.add(PaviTimer(label: label, end: date, duration: 0, isAlarm: true))
            let when = (Calendar.current.isDateInToday(date) ? "heute um " : "morgen um ") + Self.clockText(date)
            reply(label.map { "Okay\(n), ich erinnere dich \(when) an: \($0)." } ?? "Wecker ist gestellt, \(when)\(n).")
        case .timerCancel:
            let count = timers.cancelAll()
            reply(count == 0 ? "Es läuft gerade kein Timer\(n)." : (count == 1 ? "Timer gestoppt\(n)." : "Alle \(count) Timer gestoppt\(n)."))
        case .timerPause:
            let count = timers.pauseAll()
            if count > 0, let t = timers.timers.first(where: { $0.isPaused }) {
                reply((count == 1 ? "Timer pausiert" : "\(count) Timer pausiert") + "\(n). Noch \(TimeFormat.spoken(timers.remaining(t))). Sag „Timer weiter“, wenn es weitergehen soll.")
            } else {
                reply(timers.timers.contains(where: \.isPaused) ? "Der Timer ist schon pausiert\(n)." : "Es läuft gerade kein Timer\(n).")
            }
        case .timerResume:
            let count = timers.resumeAll()
            if count > 0, let t = timers.timers.first(where: { !$0.isAlarm }) {
                reply("Timer läuft weiter\(n). Noch \(TimeFormat.spoken(timers.remaining(t))).")
            } else {
                reply("Es ist kein Timer pausiert\(n).")
            }
        case .playMusic(let query, let named):
            guard let service = named ?? settings.defaultMusicService else {
                // Kein Standarddienst gewählt → Claude entscheidet.
                askClaude(transcript)
                return
            }
            playMusic(query, service: service)
        case .media(let action):
            controlMedia(action)
        case .timerStatus:
            if let next = timers.timers.first {
                let rest = TimeFormat.spoken(timers.remaining(next))
                let what = next.label.map { " bis zur Erinnerung an \($0)" } ?? (next.isAlarm ? " bis zum Wecker" : "")
                reply("Noch \(rest)\(what)\(n).")
            } else {
                reply("Es läuft gerade kein Timer\(n).")
            }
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

    /// Sucht den Titel, öffnet ihn und startet die Wiedergabe. Ohne Ansage, damit die Musik nicht übertönt wird.
    /// Pause/Weiter zuerst über den Play-Knopf der Webseite (zuverlässig, schaltet nicht versehentlich um),
    /// sonst über die Medientaste.
    private func controlMedia(_ action: MediaAction) {
        func done(_ text: String) {
            response = text
            commitHistory()
            goIdle()
        }
        func viaKey() {
            if action == .resume, timers.timers.contains(where: \.isPaused), !AudioOutput.isPlaying {
                // „Fortsetzen“ ohne Musik, aber mit pausiertem Timer → den Timer meinen.
                handle(.timerResume)
                return
            }
            guard MediaKeys.send(action) else { return reply("Gerade läuft nichts\(n).") }
            done(action == .pause ? "⏸ Pause" : action == .resume ? "▶︎ Weiter" : action == .next ? "⏭ Nächster Titel" : "⏮ Vorheriger Titel")
        }
        guard action == .pause || action == .resume else { return viaKey() }
        state = .thinking
        let gen = askGeneration
        BrowserPlayer.set(playing: action == .resume) { [weak self] outcome in
            guard let self, gen == self.askGeneration else { return }
            switch outcome {
            case .done: done(action == .pause ? "⏸ Pause" : "▶︎ Weiter")
            case .alreadyThere: done(action == .pause ? "⏸ Ist schon pausiert" : "▶︎ Läuft schon")
            case .notFound: viaKey()
            }
        }
    }

    private func playMusic(_ query: String, service: MusicService) {
        state = .thinking
        activity = "Suche „\(query)“ auf \(service.label) …"
        allowFollowUp = false   // sonst würde Pavi den Liedtext als Rückfrage verstehen
        startBargeIn()
        let gen = askGeneration
        MusicPlayer.play(query, service: service) { [weak self] result in
            guard let self, gen == self.askGeneration else { return }
            self.activity = ""
            switch result {
            case .success(let title):
                self.response = "▶︎ \(title)"
                NSSound(named: "Purr")?.play()
                self.commitHistory()
                self.goIdle()
            case .failure(let error):
                self.errorMessage = error.localizedDescription
                MusicPlayer.openSearch(query, service: service)
                self.reply("Ich habe \(query) nicht direkt gefunden\(self.n) und dir die Suche auf \(service.label) geöffnet.")
            }
        }
    }

    /// „7 Uhr 30“ / „17 Uhr“
    static func clockText(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.hour, .minute], from: date)
        let h = c.hour ?? 0, m = c.minute ?? 0
        return m == 0 ? "\(h) Uhr" : "\(h) Uhr \(m)"
    }

    // MARK: - Timer melden

    private func timerFired(_ t: PaviTimer) {
        let who = settings.trimmedName.isEmpty ? "" : "\(settings.trimmedName), "
        let text: String
        if let label = t.label {
            text = "\(who)Erinnerung: \(label)."
        } else if t.isAlarm {
            text = "\(who)es ist \(Self.clockText(t.end)). Dein Wecker."
        } else {
            text = "\(who)dein Timer über \(TimeFormat.spoken(t.duration)) ist abgelaufen."
        }
        // Mehrmals klingeln, damit man es auch aus dem Nebenraum hört.
        for i in 0..<(t.isAlarm ? 5 : 3) {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 0.9) { NSSound(named: "Glass")?.play() }
        }
        pendingAnnouncements.append(text)
        // Läuft gerade eine Antwort oder hört Pavi zu, kommt die Meldung danach.
        if state == .off || state == .waiting {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { [weak self] in
                guard let self, self.state == .off || self.state == .waiting else { return }
                self.speakPendingAnnouncements()
            }
        }
    }

    private func speakPendingAnnouncements() {
        guard !pendingAnnouncements.isEmpty else { return }
        let text = pendingAnnouncements.joined(separator: " ")
        pendingAnnouncements = []
        response = text
        spokenText = ""
        claudeDone = true
        allowFollowUp = false
        mode = .busy
        speak(text)
        startBargeIn()
    }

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

    /// Plugin-Befehl: sofort ausführen, kurz bestätigen (nur bei `speak` auch laut).
    private func runPlugin(_ match: PluginMatcher.Match, _ plugin: PluginManager.Loaded) {
        activity = plugin.manifest.name
        plugins.run(match, in: plugin) { [weak self] error in
            guard let self else { return }
            if let error {
                self.reply("Das hat in \(plugin.manifest.name) nicht geklappt: \(error)")
                return
            }
            let text = match.command.reply ?? "Erledigt"
            if match.command.speak == true {
                self.reply(text)
            } else {
                self.response = text
                self.activity = plugin.manifest.name
                self.commitHistory()
                self.goIdle()
            }
        }
    }

    private func askClaude(_ text: String, extraDir: String? = nil) {
        guard let ai = ClaudeRunner.pick(claudePath: settings.claudePath, claudeModel: settings.claudeModel) else {
            errorMessage = ClaudeRunner.RunnerError.notFound.localizedDescription
            reply("Ich finde weder Claude Code noch ChatGPT\(n). Bitte richte eins davon in Agent Studio ein.")
            return
        }
        let exe = ai.executable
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
        var opts = ClaudeRunner.Options(executable: exe, model: ai.model, workDir: settings.claudeWorkDir,
                                        allowedTools: tools, fullAccess: settings.claudeFullAccess,
                                        userName: settings.trimmedName, memories: memory.texts)
        opts.engine = ai.engine
        opts.web = tools.contains("WebSearch") || tools.contains("WebFetch")
        if let extraDir { opts.extraDirs = [extraDir] }
        opts.pluginContext = plugins.claudeContext()
        opts.mcpConfig = plugins.mcpConfigPath()
        let extraTools = plugins.claudeTools()
        if !extraTools.isEmpty && !settings.claudeFullAccess {
            opts.allowedTools += (opts.allowedTools.isEmpty ? "" : ",") + extraTools.joined(separator: ",")
        }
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
                self.speak("Tut mir leid\(self.n), \(ai.engine == .chatgpt ? "ChatGPT" : "Claude") hat nicht geantwortet.")
            } else if !self.speaker.isSpeaking {
                self.answerDone()
            }
        })
    }

    private func speakerIdle() {
        guard state == .speaking else { return }
        if claudeDone {
            answerDone()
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
