import AppKit
import AVFoundation
import ApplicationServices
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
    print("Deutsche Stimmen \(Speaker.germanVoices().map(Speaker.displayName).joined(separator: ", "))")
    _ = NeuralVoices.shared
    RunLoop.main.run(until: Date().addingTimeInterval(4))
    print("Siri-Stimmen     \(NeuralVoices.shared.isReady ? Speaker.voiceOptions().prefix(2).map(\.name).joined(separator: ", ") : "Helfer nicht bereit")")
    exit(0)
}

if let i = args.firstIndex(of: "--bridge"), i + 1 < args.count, let port = Int(args[i + 1]) {
    // Pavi --bridge 9876 ["code"] → Code (Argument oder stdin) an die Brücke eines Plugins schicken, z. B. Python an Blender.
    // So steuert Claude Blender aus seiner Shell heraus.
    let code = i + 2 < args.count ? args[i + 2]
        : String(data: FileHandle.standardInput.readDataToEndOfFile(), encoding: .utf8) ?? ""
    Bridge.send(code, port: port) { result in
        switch result {
        case .success(let out):
            if !out.isEmpty { print(out.hasSuffix("\n") ? String(out.dropLast()) : out) }
            exit(0)
        case .failure(let e):
            FileHandle.standardError.write(Data((e.localizedDescription + "\n").utf8))
            exit(1)
        }
    }
    RunLoop.main.run()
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

if let i = args.firstIndex(of: "--track-test"), i + 2 < args.count {
    // open -n Pavi.app --args --track-test 10 /pfad/bericht.txt [Analysebreite] → misst Kamera und Handerkennung.
    let seconds = Double(args[i + 1]) ?? 10
    let out = args[i + 2]
    let tracker = HandTracker()
    if i + 3 < args.count, let w = Int(args[i + 3]) { tracker.analysisWidth = w }
    var frames = 0, hands = 0
    var ms: [Double] = []
    var conf: [Double] = []
    var steps: [Double] = []
    var smoothSteps: [Double] = []
    var lastPalm: CGPoint?
    var lastSmooth: CGPoint?
    let smoother = HandSmoother()
    var bridged = 0
    var firstT: Double?, lastT = 0.0
    tracker.onFrame = { frame, _, t in
        frames += 1
        if firstT == nil { firstT = t }
        lastT = t
        ms.append(tracker.lastVisionMs)
        let sm = smoother.update(frame, t: t)
        if frame == nil && sm != nil { bridged += 1 }
        if let s = sm.flatMap(HandMetrics.init) {
            if let p = lastSmooth { smoothSteps.append(hypot(s.palm.x - p.x, s.palm.y - p.y) * 1000) }
            lastSmooth = s.palm
        } else {
            lastSmooth = nil
        }
        if let f = frame, let m = HandMetrics(f) {
            hands += 1
            conf.append(Double(tracker.lastConfidence))
            if let p = lastPalm { steps.append(hypot(m.palm.x - p.x, m.palm.y - p.y) * 1000) }
            lastPalm = m.palm
        } else {
            lastPalm = nil
        }
    }
    tracker.start { error in if let error { try? "Fehler: \(error)".write(toFile: out, atomically: true, encoding: .utf8); exit(1) } }
    DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
        tracker.queue.sync {
            func avg(_ a: [Double]) -> Double { a.isEmpty ? 0 : a.reduce(0, +) / Double(a.count) }
            func pct(_ a: [Double], _ p: Double) -> Double { a.isEmpty ? 0 : a.sorted()[min(a.count - 1, Int(Double(a.count) * p))] }
            let dur = max(lastT - (firstT ?? lastT), 0.001)
            let ct = tracker.cameraTimes
            let camFps = ct.count > 1 ? Double(ct.count - 1) / max(ct.last! - ct.first!, 0.001) : 0
            let report = """
            Format:        \(tracker.activeFormat), Bilder \(tracker.bufferSize)
            Bilder:        \(frames) in \(String(format: "%.1f", dur)) s → \(String(format: "%.1f", Double(frames) / dur)) fps
            Kamera:        \(String(format: "%.1f", camFps)) fps geliefert, \(tracker.droppedFrames) verworfen
            Vision:        Ø \(String(format: "%.1f", avg(ms))) ms, 95 % \(String(format: "%.1f", pct(ms, 0.95))) ms
            Hand erkannt:  \(hands) von \(frames) Bildern (\(frames > 0 ? 100 * hands / frames : 0) %)
            Konfidenz:     Ø \(String(format: "%.2f", avg(conf)))
            Handbewegung:  Median \(String(format: "%.1f", pct(steps, 0.5))) ‰ pro Bild roh, \(String(format: "%.1f", pct(smoothSteps, 0.5))) ‰ geglättet (Zittern, wenn die Hand stillhält)
            Überbrückt:    \(bridged) Bilder ohne Erkennung
            """
            try? report.write(toFile: out, atomically: true, encoding: .utf8)
        }
        exit(0)
    }
    RunLoop.main.run()
}

if let i = args.firstIndex(of: "--media"), i + 1 < args.count {
    // open -n Pavi.app --args --media pause|resume|next|previous → Medientaste testen (braucht Pavis Bedienungshilfen-Recht).
    let action: MediaAction? = ["pause": .pause, "resume": .resume, "next": .next, "previous": .previous][args[i + 1]]
    if let action, action == .pause || action == .resume {
        // Wie der Sprachbefehl: erst über den Play-Knopf der Seite.
        BrowserPlayer.set(playing: action == .resume) { outcome in
            print("Knopf: \(outcome)")
            if outcome == .notFound { print("Medientaste: \(MediaKeys.send(action))") }
            exit(0)
        }
        RunLoop.main.run()
    }
    if let action { print("Gesendet: \(MediaKeys.send(action))") }
    exit(0)
}

if args.contains("--ax-dump") {
    // open -n Pavi.app --args --ax-dump [--press] net.imput.helium → Knöpfe im Browserfenster auflisten, ggf. Play/Pause drücken.
    if let app = NSRunningApplication.runningApplications(withBundleIdentifier: args.last ?? "").first {
        BrowserPlayer.enableWebAccessibility(pid: app.processIdentifier)
        Thread.sleep(forTimeInterval: 3)
        let b = BrowserPlayer.findButton(pid: app.processIdentifier) { print($0) }
        print("Ergebnis: \(b.map { "\($0.label) spielt=\($0.isPlaying) Mitte=\(String(describing: BrowserPlayer.center($0)))" } ?? "nichts")")
        if args.contains("--press"), let b {
            print("AXPress: \(BrowserPlayer.press(b))")
            Thread.sleep(forTimeInterval: 2.5)
            let after = BrowserPlayer.findButton(pid: app.processIdentifier)
            print("Danach: \(after.map { "\($0.label) spielt=\($0.isPlaying)" } ?? "nichts"), Ton: \(AudioOutput.isPlaying)")
        }
        BrowserPlayer.disableEnhancedAccessibility(pid: app.processIdentifier)
    }
    exit(0)
}

if let i = args.firstIndex(of: "--play"), i + 1 < args.count {
    // Pavi --play "Titel" → testet Suchen, Öffnen und Abspielen ohne Mikrofon.
    PlayWatcher.log = { print($0) }
    MusicPlayer.play(args[i + 1], service: .youtubeMusic) { result in print("Gefunden: \(result)") }
    DispatchQueue.main.asyncAfter(deadline: .now() + 15) {
        print("Nach 15 s spielt etwas: \(AudioOutput.isPlaying)")
        exit(0)
    }
    RunLoop.main.run()
}

if let i = args.firstIndex(of: "--say"), i + 1 < args.count {
    // Pavi --say "Text" → spricht mit der eingestellten Stimme (wie im Assistenten) und meldet, welcher Weg genutzt wurde.
    _ = NeuralVoices.shared
    RunLoop.main.run(until: Date().addingTimeInterval(3))
    let s = Speaker()
    s.rate = Float(AppSettings.shared.speechRate)
    s.voiceIdentifier = AppSettings.shared.voiceIdentifier
    s.pitch = Float(AppSettings.shared.speechPitch)
    let start = Date()
    s.onIdle = {
        print(String(format: "Fertig nach %.1f s (Siri-Helfer bereit: %@)", Date().timeIntervalSince(start), NeuralVoices.shared.isReady ? "ja" : "nein"))
        exit(0)
    }
    s.say(args[i + 1])
    RunLoop.main.run(until: Date().addingTimeInterval(30))
    print("Zeitüberschreitung")
    exit(1)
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
