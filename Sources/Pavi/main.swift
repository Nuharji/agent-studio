import AppKit
import PaviCore

let args = CommandLine.arguments

if args.contains("--diagnose") {
    // Pavi.app/Contents/MacOS/Pavi --diagnose → zeigt Berechtigungen und gefundene Claude-CLI.
    let p = Permissions()
    p.refresh()
    func mark(_ b: Bool) -> String { b ? "✓" : "✗" }
    print("Kamera           \(mark(p.camera))")
    print("Mikrofon         \(mark(p.microphone))")
    print("Spracherkennung  \(mark(p.speech))")
    print("Bedienungshilfen \(mark(p.accessibility))")
    print("Claude Code      \(ClaudeRunner.locate(custom: AppSettings.shared.claudePath) ?? "nicht gefunden")")
    print("Deutsche Stimmen \(Speaker.germanVoices().prefix(3).map(\.name).joined(separator: ", "))")
    exit(0)
}

if let i = args.firstIndex(of: "--ask"), i + 1 < args.count {
    // Pavi.app/Contents/MacOS/Pavi --ask "Frage" [--silent] → testet die Claude-Kette ohne Mikrofon.
    let question = args[i + 1]
    let silent = args.contains("--silent")
    let s = AppSettings.shared
    guard let exe = ClaudeRunner.locate(custom: s.claudePath) else { print("Claude Code nicht gefunden"); exit(1) }
    let runner = ClaudeRunner()
    let speaker = Speaker()
    var done = false
    speaker.onIdle = { if done { exit(0) } }
    let command = CommandParser.parse(question)
    print("Befehl: \(command)")
    let opts = ClaudeRunner.Options(executable: exe, model: s.claudeModel, workDir: s.claudeWorkDir,
                                    allowedTools: s.claudeAllowedTools, fullAccess: s.claudeFullAccess,
                                    userName: s.trimmedName, memories: MemoryStore().texts)
    // Wie im Assistenten: Sätze vorlesen, sobald sie fertig geschrieben sind.
    var streamer = SentenceStreamer()
    let start = Date()
    func sayLine(_ s: String) {
        print(String(format: "🗣 %.1fs  %@", Date().timeIntervalSince(start), s))
        if !silent { speaker.say(SpeechText.clean(s)) }
    }
    runner.ask(question, options: opts, onEvent: { e in
        switch e {
        case .textDelta(let d): streamer.append(d).forEach(sayLine)
        case .blockEnd: if let rest = streamer.flush() { sayLine(rest) }
        default: print(String(format: "→ %.1fs  %@", Date().timeIntervalSince(start), "\(e)"))
        }
    }, onFinish: { err in
        if let err { print("Fehler: \(err)"); exit(1) }
        done = true
        if silent || !speaker.isSpeaking { exit(0) }
    })
    RunLoop.main.run()
}

if let i = args.firstIndex(of: "--media"), i + 1 < args.count {
    // open -n Pavi.app --args --media pause|resume|next|previous → Medientaste testen (braucht Pavis Bedienungshilfen-Recht).
    let action: MediaAction? = ["pause": .pause, "resume": .resume, "next": .next, "previous": .previous][args[i + 1]]
    if let action { print("Gesendet: \(MediaKeys.send(action))") }
    exit(0)
}

if let i = args.firstIndex(of: "--play"), i + 1 < args.count {
    // Pavi --play "Titel" → testet Suchen, Öffnen und Abspielen ohne Mikrofon.
    MusicPlayer.play(args[i + 1], service: .youtubeMusic) { result in print("Gefunden: \(result)") }
    DispatchQueue.main.asyncAfter(deadline: .now() + 10) {
        print("Nach 10 s spielt etwas: \(AudioOutput.isPlaying)")
        exit(0)
    }
    RunLoop.main.run()
}

if let i = args.firstIndex(of: "--render-hud"), i + 1 < args.count {
    // Pavi --render-hud bild.png → rendert drei HUD-Zustände mit Beispieldaten (zur Kontrolle des Designs).
    MainActor.assumeIsolated { renderHUDPreview(to: args[i + 1]) }
    exit(0)
}

// Normale App: Menüleisten-App (kein Dock-Symbol, siehe LSUIElement in Info.plist).
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
