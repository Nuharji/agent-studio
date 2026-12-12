import CoreGraphics
import Foundation
import Testing
@testable import PaviCore

// MARK: - Synthetische Hände

enum FingerState { case extended, folded }

/// Baut eine Hand: Handgelenk unten, Finger zeigen nach oben (y wächst nach unten).
func makeHand(index: FingerState = .extended, middle: FingerState = .extended,
              ring: FingerState = .extended, little: FingerState = .extended,
              thumb: String = "out", offset: CGPoint = .zero) -> HandFrame {
    var p: [Joint: CGPoint] = [:]
    func put(_ j: Joint, _ x: CGFloat, _ y: CGFloat) { p[j] = CGPoint(x: x + offset.x, y: y + offset.y) }
    put(.wrist, 0.5, 0.8)
    let xs: [(Finger, CGFloat, FingerState)] = [(.index, 0.44, index), (.middle, 0.48, middle), (.ring, 0.52, ring), (.little, 0.56, little)]
    for (f, x, s) in xs {
        put(f.mcp, x, 0.6)
        switch s {
        case .extended:
            put(f.pip, x, 0.5); put(f.dip, x, 0.45); put(f.tip, x, 0.4)
        case .folded:
            put(f.pip, x, 0.55); put(f.dip, x, 0.6); put(f.tip, x, 0.63)
        }
    }
    put(.thumbCMC, 0.45, 0.76)
    put(.thumbMP, 0.41, 0.7)
    switch thumb {
    case "out":
        put(.thumbIP, 0.36, 0.66); put(.thumbTip, 0.30, 0.62)
    case "pinchIndex":
        put(.indexPIP, 0.44, 0.5); put(.indexDIP, 0.45, 0.47); put(.indexTip, 0.46, 0.47)
        put(.thumbIP, 0.44, 0.55); put(.thumbTip, 0.46, 0.48)
    case "pinchMiddle":
        put(.middlePIP, 0.48, 0.5); put(.middleDIP, 0.49, 0.47); put(.middleTip, 0.50, 0.47)
        put(.thumbIP, 0.46, 0.55); put(.thumbTip, 0.50, 0.48)
    default: // eingeklappt
        put(.thumbIP, 0.45, 0.66); put(.thumbTip, 0.47, 0.64)
    }
    return HandFrame(points: p, aspect: 1)
}

func pose(_ f: HandFrame) -> Pose { PoseClassifier.classify(HandMetrics(f)!) }

// MARK: - Posen

@Test func classifiesPoses() {
    #expect(pose(makeHand()) == .openPalm)
    #expect(pose(makeHand(middle: .folded, ring: .folded, little: .folded, thumb: "in")) == .pointer)
    #expect(pose(makeHand(index: .folded, middle: .folded, ring: .folded, little: .folded, thumb: "in")) == .fist)
    #expect(pose(makeHand(ring: .folded, little: .folded, thumb: "in")) == .victory)
    #expect(pose(makeHand(index: .folded, middle: .folded, ring: .folded, little: .extended, thumb: "out")) == .phone)
    #expect(pose(makeHand(thumb: "pinchIndex")) == .pinchIndex)
    #expect(pose(makeHand(thumb: "pinchMiddle")) == .pinchMiddle)
}

@Test func fistIsNotAClick() {
    // Daumen liegt in der Faust nah an den Fingerspitzen – darf trotzdem kein Klick sein.
    var f = makeHand(index: .folded, middle: .folded, ring: .folded, little: .folded, thumb: "in")
    f.points[.thumbTip] = f.points[.indexTip]
    #expect(pose(f) == .fist)
}

// MARK: - Engine

final class Recorder: InputSink {
    var cursorPosition = CGPoint(x: 500, y: 400)
    var moves: [CGPoint] = []
    var events: [String] = []
    var scrolled = (dx: 0, dy: 0)
    var actions: [SystemAction] = []
    var voice = 0

    func moveCursor(to point: CGPoint, dragging: Bool) {
        cursorPosition = point
        moves.append(point)
        if dragging { events.append("drag") }
    }
    func mouseDown(_ b: MouseButton, at p: CGPoint, clickCount: Int) { events.append("down-\(b)-\(clickCount)") }
    func mouseUp(_ b: MouseButton, at p: CGPoint, clickCount: Int) { events.append("up-\(b)-\(clickCount)") }
    func scroll(dx: Int32, dy: Int32) { scrolled.dx += Int(dx); scrolled.dy += Int(dy) }
    func perform(_ a: SystemAction) { actions.append(a) }
    func activateVoice() { voice += 1 }
}

func engine() -> (GestureEngine, Recorder) {
    var c = GestureConfig()
    c.screenBounds = CGRect(x: 0, y: 0, width: 2000, height: 1200)
    let e = GestureEngine(config: c)
    let r = Recorder()
    e.sink = r
    return (e, r)
}

/// Spielt `count` Bilder ab 30 fps ab.
func feed(_ e: GestureEngine, _ f: (Int) -> HandFrame?, from start: Int = 0, count: Int, t0: inout Double) {
    for i in 0..<count {
        e.update(f(start + i), t: t0)
        t0 += 1.0 / 30.0
    }
}

@Test func pointerMovesCursorRelativeWithoutJump() {
    let (e, r) = engine()
    var t = 0.0
    feed(e, { i in makeHand(offset: CGPoint(x: 0.004 * CGFloat(i), y: 0)) }, count: 30, t0: &t)
    #expect(!r.moves.isEmpty)
    #expect(abs(r.moves.first!.x - 500) < 20)    // kein Sprung beim Erscheinen
    #expect(r.cursorPosition.x > 600)            // Hand nach rechts → Zeiger nach rechts
    #expect(abs(r.cursorPosition.y - 400) < 5)
}

@Test func pinchClicksAndDoubleClicks() {
    let (e, r) = engine()
    var t = 0.0
    let open = { (_: Int) in makeHand() }
    let pinch = { (_: Int) in makeHand(thumb: "pinchIndex") }
    feed(e, open, count: 5, t0: &t)
    feed(e, pinch, count: 4, t0: &t)
    feed(e, open, count: 3, t0: &t)
    feed(e, pinch, count: 4, t0: &t)
    feed(e, open, count: 3, t0: &t)
    let clicks = r.events.filter { $0.hasPrefix("down") || $0.hasPrefix("up") }
    #expect(clicks == ["down-left-1", "up-left-1", "down-left-2", "up-left-2"])
    #expect(!r.events.contains("drag"))
}

@Test func pinchAndMoveDrags() {
    let (e, r) = engine()
    var t = 0.0
    feed(e, { _ in makeHand() }, count: 5, t0: &t)
    feed(e, { i in makeHand(thumb: "pinchIndex", offset: CGPoint(x: 0.01 * CGFloat(i), y: 0)) }, count: 20, t0: &t)
    feed(e, { _ in makeHand(offset: CGPoint(x: 0.2, y: 0)) }, count: 3, t0: &t)
    #expect(r.events.first == "down-left-1")
    #expect(r.events.contains("drag"))
    #expect(r.events.last == "up-left-1")
}

@Test func rightClick() {
    let (e, r) = engine()
    var t = 0.0
    feed(e, { _ in makeHand() }, count: 5, t0: &t)
    feed(e, { _ in makeHand(thumb: "pinchMiddle") }, count: 4, t0: &t)
    #expect(r.events == ["down-right-1", "up-right-1"])
}

@Test func victoryScrolls() {
    let (e, r) = engine()
    var t = 0.0
    feed(e, { _ in makeHand() }, count: 5, t0: &t)
    feed(e, { i in makeHand(ring: .folded, little: .folded, thumb: "in", offset: CGPoint(x: 0, y: -0.01 * CGFloat(i))) }, count: 20, t0: &t)
    #expect(r.scrolled.dy < -50)   // Hand hoch → Inhalt hoch
}

@Test func phoneGestureActivatesVoiceOnce() {
    let (e, r) = engine()
    var t = 0.0
    feed(e, { _ in makeHand() }, count: 5, t0: &t)
    feed(e, { _ in makeHand(index: .folded, middle: .folded, ring: .folded, little: .extended, thumb: "out") }, count: 40, t0: &t)
    #expect(r.voice == 1)
}

@Test func swipeSwitchesSpace() {
    let (e, r) = engine()
    var t = 0.0
    feed(e, { _ in makeHand() }, count: 5, t0: &t)
    feed(e, { i in makeHand(offset: CGPoint(x: -0.05 * CGFloat(i), y: 0)) }, count: 8, t0: &t)
    #expect(r.actions == [.spaceRight])
}

@Test func losingHandReleasesButton() {
    let (e, r) = engine()
    var t = 0.0
    feed(e, { _ in makeHand() }, count: 5, t0: &t)
    feed(e, { _ in makeHand(thumb: "pinchIndex") }, count: 4, t0: &t)
    feed(e, { _ in nil }, count: 15, t0: &t)
    #expect(r.events == ["down-left-1", "up-left-1"])
}

@Test func disabledGesturesDoNothing() {
    let (e, r) = engine()
    e.config.disabled = [.click, .scroll, .spaces, .voice, .rightClick]
    var t = 0.0
    feed(e, { _ in makeHand() }, count: 5, t0: &t)
    feed(e, { _ in makeHand(thumb: "pinchIndex") }, count: 4, t0: &t)
    feed(e, { _ in makeHand() }, count: 3, t0: &t)
    feed(e, { _ in makeHand(thumb: "pinchMiddle") }, count: 4, t0: &t)
    feed(e, { _ in makeHand() }, count: 3, t0: &t)
    feed(e, { i in makeHand(ring: .folded, little: .folded, thumb: "in", offset: CGPoint(x: 0, y: -0.01 * CGFloat(i))) }, count: 20, t0: &t)
    feed(e, { _ in makeHand(index: .folded, middle: .folded, ring: .folded, little: .extended, thumb: "out") }, count: 40, t0: &t)
    feed(e, { _ in makeHand() }, count: 5, t0: &t)
    feed(e, { i in makeHand(offset: CGPoint(x: -0.05 * CGFloat(i), y: 0)) }, count: 8, t0: &t)
    #expect(r.events.filter { !$0.hasPrefix("drag") }.isEmpty)
    #expect(r.scrolled.dy == 0)
    #expect(r.voice == 0)
    #expect(r.actions.isEmpty)
}

@Test func disabledMoveAndDrag() {
    let (e, r) = engine()
    e.config.disabled = [.move, .drag]
    var t = 0.0
    feed(e, { i in makeHand(offset: CGPoint(x: 0.004 * CGFloat(i), y: 0)) }, count: 30, t0: &t)
    #expect(r.moves.isEmpty)                       // Zeiger bleibt stehen
    feed(e, { i in makeHand(thumb: "pinchIndex", offset: CGPoint(x: 0.01 * CGFloat(i), y: 0)) }, count: 20, t0: &t)
    feed(e, { _ in makeHand() }, count: 3, t0: &t)
    #expect(r.events == ["down-left-1", "up-left-1"]) // Klick ja, Ziehen nein
}

/// „L“-Hand: Zeigefinger gestreckt, Daumen abgespreizt; k = 1 weit offen … 0 Daumen an der Zeigefingerspitze.
func zoomHand(_ k: CGFloat) -> HandFrame {
    var f = makeHand(middle: .folded, ring: .folded, little: .folded, thumb: "out")
    f.points[.thumbTip] = CGPoint(x: 0.44 - 0.16 * k, y: 0.40 + 0.22 * k)
    f.points[.thumbIP] = CGPoint(x: 0.40 - 0.04 * k, y: 0.62)
    return f
}

@Test func zoomGesture() {
    #expect(pose(zoomHand(1)) == .zoom)
    let (e, r) = engine()
    var t = 0.0
    feed(e, { _ in makeHand() }, count: 5, t0: &t)
    feed(e, { _ in zoomHand(0.7) }, count: 5, t0: &t)
    feed(e, { i in zoomHand(0.7 + 0.03 * CGFloat(i)) }, count: 10, t0: &t)   // öffnen → hineinzoomen
    let zoomIns = r.actions.filter { $0 == .zoomIn }.count
    #expect(zoomIns >= 1)
    feed(e, { i in zoomHand(1.0 - 0.06 * CGFloat(i)) }, count: 17, t0: &t)   // schließen → herauszoomen …
    feed(e, { _ in makeHand(middle: .folded, ring: .folded, little: .folded, thumb: "pinchIndex") }, count: 6, t0: &t)
    #expect(r.actions.contains(.zoomOut))
    #expect(!r.events.contains { $0.hasPrefix("down") })   // … und am Ende kein Klick
    #expect(r.moves.count < 12)                             // Zeiger bleibt beim Zoomen weitgehend stehen
}

@Test func zoomDisabledActsAsPointer() {
    let (e, r) = engine()
    e.config.disabled = [.zoom]
    var t = 0.0
    feed(e, { i in zoomHand(0.6 + 0.04 * CGFloat(i)) }, count: 15, t0: &t)
    #expect(r.actions.isEmpty)
    #expect(e.stablePose == .pointer)
}

@Test func filterSmoothsJitter() {
    var f = OneEuroFilter(minCutoff: 1, beta: 0)
    var out: [Double] = []
    for i in 0..<60 { out.append(f.filter(i % 2 == 0 ? 100 : 104, t: Double(i) / 30)) }
    let tail = out.suffix(10)
    #expect(tail.max()! - tail.min()! < 3)
}

// MARK: - Sprache

@Test func wakeWordVariants() {
    let w = WakeWordMatcher()
    #expect(w.command(in: "Hey Pavi, wie wird das Wetter morgen?") == "wie wird das wetter morgen")
    #expect(w.command(in: "äh hey Cloud öffne Safari") == "öffne safari")
    #expect(w.command(in: "Hallo Claude") == "")
    #expect(w.command(in: "ich gehe heute nach Hause") == nil)
    #expect(w.command(in: "Hey Pavi stopp hey Pavi was ist 2+2") == "was ist 2+2")
    #expect(WakeWordMatcher(extraPhrases: ["Computer"]).command(in: "Computer licht an") == "licht an")
}

@Test func customKeywords() {
    let w = WakeWordMatcher(extraPhrases: ["Jarvis", " Mein Freund "])
    #expect(w.command(in: "Hey Jarvis, wie spät ist es?") == "wie spät ist es")
    #expect(w.command(in: "jarvis öffne Safari") == "öffne safari")              // allein, wie „Pavi“
    #expect(w.command(in: "Okay meinfreund mach Musik an") == "mach musik an")   // Leerzeichen darf fehlen
    #expect(w.command(in: "Hey Pavi was geht") == "was geht")                     // Pavi bleibt aktiv
    // Nur ganze Wörter: „Jarvisse“ ist kein Weckwort.
    #expect(w.command(in: "die jarvisse sind da") == nil)
    #expect(WakeWordMatcher(extraPhrases: ["Computer"]).command(in: "mein computerspiel startet") == nil)
}

@Test func keywordOptions() {
    let greet = WakeWordMatcher(extraPhrases: ["Computer"], keywordsNeedGreeting: true)
    #expect(greet.command(in: "der computer ist langsam") == nil)
    #expect(greet.command(in: "Hallo Computer, Licht an") == "licht an")

    let noPavi = WakeWordMatcher(extraPhrases: ["Jarvis"], includePavi: false, includeClaude: false)
    #expect(noPavi.command(in: "Hey Pavi wie spät") == nil)
    #expect(noPavi.command(in: "Hey Claude wie spät") == nil)
    #expect(noPavi.command(in: "Hey Jarvis wie spät") == "wie spät")
    #expect(noPavi.contextualStrings == ["Jarvis", "Hey Jarvis"])

    #expect(WakeWordMatcher(includePavi: false, includeClaude: false).isEmpty)
    #expect(WakeWordMatcher.cleanKeywords(["Jarvis", "jarvis!", " ", "K.I.T.T."]) == ["jarvis", "kitt"])
}

@Test func wakeWordMisrecognitions() {
    let w = WakeWordMatcher()
    // So schreibt die deutsche Erkennung "Hey Pavi" gern.
    #expect(w.command(in: "Hey Pawi mach das Licht an") == "mach das licht an")
    #expect(w.command(in: "Heypavi wie spät ist es") == "wie spät ist es")
    #expect(w.command(in: "Ey, Bavi! Öffne Mail") == "öffne mail")
    #expect(w.command(in: "Pavy wie spät ist es") == "wie spät ist es")      // ohne "Hey"
    #expect(w.command(in: "hay pa wie öffne Notizen") == "öffne notizen")
    #expect(w.command(in: "Paffi") == "")
    // Keine Fehlauslösung bei normaler Sprache.
    #expect(w.command(in: "Wir haben heute Pause und dann gehe ich nach Hause") == nil)
    #expect(w.command(in: "das Baby schläft und der Papa liest") == nil)
    #expect(w.command(in: "eine Wolke am Himmel") == nil)
}

@Test func localCommands() {
    #expect(CommandParser.parse("Stopp") == .stop)
    #expect(CommandParser.parse("neues Gespräch bitte") == .newConversation)
    #expect(CommandParser.parse("Gestensteuerung aus") == .gestures(false))
    #expect(CommandParser.parse("gestensteuerung einschalten") == .gestures(true))
    #expect(CommandParser.parse("öffne Safari") == .openApp("Safari"))
    #expect(CommandParser.parse("starte die App Notizen") == .openApp("Notizen"))
    #expect(CommandParser.parse("Schreibe Hallo Welt") == .type("Hallo Welt"))
    #expect(CommandParser.parse("drücke Enter") == .key("enter"))
    #expect(CommandParser.parse("öffne Safari und suche nach Pizza") == .ask("öffne Safari und suche nach Pizza"))
    #expect(CommandParser.parse("Wie spät ist es?") == .ask("Wie spät ist es"))
}

@Test func featureToggles() {
    #expect(CommandParser.parse("Gesten aus") == .gestures(false))
    #expect(CommandParser.parse("schalte die Gesten wieder an") == .gestures(true))
    #expect(CommandParser.parse("Kamera ausschalten") == .gestures(false))
    #expect(CommandParser.parse("Spracherkennung aus") == .voice(false))
    #expect(CommandParser.parse("Stimmerkennung ausschalten") == .voice(false))
    #expect(CommandParser.parse("Sprachsteuerung einschalten") == .voice(true))
    #expect(CommandParser.parse("Mikrofon aus") == .voice(false))
    #expect(CommandParser.parse("Hör nicht mehr zu") == .voice(false))
    #expect(CommandParser.parse("Alles aus") == .allFeatures(false))
    #expect(CommandParser.parse("Gesten und Spracherkennung an") == .allFeatures(true))
    // Längere Fragen und Sätze ohne an/aus gehen weiter an Claude.
    #expect(CommandParser.parse("Erklär mir bitte wie ich bei FaceTime die Kamera ausschalten kann") ==
            .ask("Erklär mir bitte wie ich bei FaceTime die Kamera ausschalten kann"))
    #expect(CommandParser.parse("Stell die Sprache auf Englisch") == .ask("Stell die Sprache auf Englisch"))
    #expect(CommandParser.parse("Mach die Musik aus") == .media(.pause))
}

@Test func previewCommands() {
    #expect(CommandParser.parse("Kamera minimieren") == .preview(false))
    #expect(CommandParser.parse("Kamerabild ausblenden") == .preview(false))
    #expect(CommandParser.parse("Vorschau aus") == .preview(false))
    #expect(CommandParser.parse("Kamerabild wieder einblenden") == .preview(true))
    #expect(CommandParser.parse("Kamera maximieren") == .preview(true))
    #expect(CommandParser.parse("Kamera aus") == .gestures(false))   // bloße Kamera an/aus = Gesten
}

@Test func commandAfterWakeWordAndPause() {
    // So kommt es bei „Hey Pavi … (Pause) … wie spät ist es“ von der Erkennung:
    let w = WakeWordMatcher()
    var acc = TranscriptAccumulator()
    for part in ["Hey", "Hey Pavi", "Hey Pavi."] { acc.update(part) }
    #expect(w.command(in: acc.text) == "")
    for part in ["Wie", "Wie spät", "Wie spät ist es"] { acc.update(part) }   // neuer Abschnitt ohne Weckwort
    #expect(w.command(in: acc.text) == "wie spät ist es")
}

@Test func accumulatorKeepsRevisionsInOneSegment() {
    var acc = TranscriptAccumulator()
    for part in ["Öffne", "Öffne Sa", "Öffne Safari", "Öffne Safari und such"] { acc.update(part) }
    #expect(acc.text == "Öffne Safari und such")
    acc.commitSegment()                 // Erkennung wurde neu gestartet
    acc.update("nach Pizza")
    #expect(acc.text == "Öffne Safari und such nach Pizza")
    acc.reset()
    #expect(acc.text == "")
}

@Test func streamsSentences() {
    var s = SentenceStreamer()
    #expect(s.append("Hallo Jam") == [])
    #expect(s.append("ie! Morgen wird es z. B. am 3. Mai son") == ["Hallo Jamie!"])
    #expect(s.append("nig. Noch") == ["Morgen wird es z. B. am 3. Mai sonnig."])
    #expect(s.append(" was?\nJa") == ["Noch was?"])
    #expect(s.flush() == "Ja")
    #expect(s.flush() == nil)
}

@Test func parsesPartialMessages() {
    #expect(ClaudeStreamParser.parse(line: #"{"type":"stream_event","event":{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"Hal"}}}"#) == [.textDelta("Hal")])
    #expect(ClaudeStreamParser.parse(line: #"{"type":"stream_event","event":{"type":"content_block_stop","index":0}}"#) == [.blockEnd])
    #expect(ClaudeStreamParser.parse(line: #"{"type":"stream_event","event":{"type":"message_start"}}"#).isEmpty)
}

@Test func screenQuestions() {
    #expect(ScreenIntent.refersToScreen("Was steht hier?"))
    #expect(ScreenIntent.refersToScreen("Fasse diese Seite zusammen"))
    #expect(ScreenIntent.refersToScreen("Was ist auf meinem Bildschirm"))
    #expect(ScreenIntent.refersToScreen("Erklär mir diese Fehlermeldung"))
    #expect(!ScreenIntent.refersToScreen("Wie spät ist es"))
    #expect(!ScreenIntent.refersToScreen("Öffne Safari"))
}

@Test func interruptions() {
    let w = WakeWordMatcher()
    let speaking = "Morgen wird es sonnig, Jamie. Halt dich warm."
    #expect(InterruptDetector.check(heard: "Stopp", speaking: speaking, matcher: w) == .stop)
    #expect(InterruptDetector.check(heard: "hey pavi wie spät ist es", speaking: speaking, matcher: w) == .command("wie spät ist es"))
    // Echo von Pavis eigener Stimme löst nichts aus – auch nicht „halt“.
    #expect(InterruptDetector.check(heard: "morgen wird es sonnig jamie halt dich warm", speaking: speaking, matcher: w) == nil)
    #expect(InterruptDetector.check(heard: "stopp", speaking: "Drücke dann auf Stopp.", matcher: w) == nil)
    #expect(CommandParser.parse("Gesten kalibrieren") == .calibrate)
}

@Test func calibrationFromSamples() {
    func m(_ hand: HandFrame) -> HandMetrics { HandMetrics(hand)! }
    let open = Array(repeating: m(makeHand()), count: 12)
    let fist = Array(repeating: m(makeHand(index: .folded, middle: .folded, ring: .folded, little: .folded, thumb: "in")), count: 12)
    let pinch = Array(repeating: m(makeHand(thumb: "pinchIndex")), count: 12)
    let phone = Array(repeating: m(makeHand(index: .folded, middle: .folded, ring: .folded, little: .extended, thumb: "out")), count: 12)
    let r = Calibrator.calibrate([.open: open, .fist: fist, .pinch: pinch, .phone: phone])!
    #expect(r.thresholds.folded > 0.9 && r.thresholds.folded < r.thresholds.extended && r.thresholds.extended < 2.0)
    #expect(r.thresholds.pinchEnter > 0.15 && r.thresholds.pinchEnter < r.thresholds.pinchExit)
    // Mit den kalibrierten Werten werden alle Posen weiter richtig erkannt.
    let t = r.thresholds
    #expect(PoseClassifier.classify(open[0], t: t) == .openPalm)
    #expect(PoseClassifier.classify(fist[0], t: t) == .fist)
    #expect(PoseClassifier.classify(pinch[0], t: t) == .pinchIndex)
    #expect(PoseClassifier.classify(phone[0], t: t) == .phone)
    #expect(Calibrator.calibrate([.open: open]) == nil)   // zu wenig Daten
}

@Test func parsesClaudeStream() {
    #expect(ClaudeStreamParser.parse(line: #"{"type":"system","subtype":"init","session_id":"abc"}"#) == [.sessionStarted(id: "abc")])
    #expect(ClaudeStreamParser.parse(line: #"{"type":"assistant","message":{"content":[{"type":"text","text":"Ich öffne Safari."},{"type":"tool_use","name":"Bash"}]}}"#)
            == [.assistantText("Ich öffne Safari."), .toolUse(name: "Bash")])
    #expect(ClaudeStreamParser.parse(line: #"{"type":"result","subtype":"success","is_error":false,"result":"Fertig.","session_id":"abc"}"#)
            == [.result(text: "Fertig.", sessionId: "abc", isError: false)])
    #expect(ClaudeStreamParser.parse(line: "kein json").isEmpty)
}

@Test func speakableText() {
    #expect(SpeechText.speakable("Um 14:30 Uhr sind es 12°C und 80 % Regen.") == "Um 14 Uhr 30 sind es 12 Grad und 80 Prozent Regen.")
    #expect(SpeechText.speakable("Treffen um 9:00, z. B. im Café (2. Stock) 😀") == "Treffen um 9 Uhr, zum Beispiel im Café, 2. Stock")
    #expect(SpeechText.speakable("Kostet ca. 5 € bzw. 6 €") == "Kostet circa 5 Euro beziehungsweise 6 Euro")
    #expect(SpeechText.sentences("Klar, Jamie. Das ist erledigt! Noch was?\nOkay.") == ["Klar, Jamie.", "Das ist erledigt!", "Noch was?", "Okay."])
    #expect(SpeechText.sentences("Am 3. Mai ist es so weit.") == ["Am 3. Mai ist es so weit."])
}

@Test func cleansMarkdownForSpeech() {
    #expect(SpeechText.clean("## Titel\n- **fett** und `code`\n[Link](https://x.de)") == "Titel\nfett und code\nLink")
}

// MARK: - Zwei-Hand-Scheren

/// Zwei Scheren-Hände; dx = horizontaler Abstand der Hände (Handgröße ≈ 0.2).
func scissorsPair(dx: CGFloat, pose: String = "scissors") -> [HandFrame] {
    func hand(_ x: CGFloat) -> HandFrame {
        pose == "scissors" ? makeHand(ring: .folded, little: .folded, thumb: "in", offset: CGPoint(x: x, y: 0))
                           : makeHand(offset: CGPoint(x: x, y: 0))
    }
    return [hand(-dx / 2), hand(dx / 2)]
}

/// Spielt Schritte (Hände, Anzahl Bilder) mit 30 Bildern/s ab und zählt die Auslösungen.
func runScissors(_ d: ScissorsDetector, _ steps: [([HandFrame], Int)], start: Double = 0) -> (fired: Int, t: Double) {
    var t = start
    var fired = 0
    for (hands, frames) in steps {
        for _ in 0..<frames {
            if d.update(hands: hands, t: t) { fired += 1 }
            t += 1.0 / 30
        }
    }
    return (fired, t)
}

@Test func scissorsInOutInFires() {
    let d = ScissorsDetector()
    let far = scissorsPair(dx: 0.6), near = scissorsPair(dx: 0.1)
    let r = runScissors(d, [(far, 5), (near, 5), (far, 5), (near, 5)])
    #expect(r.fired == 1)
    #expect(d.holdsHands(at: r.t))
    // Direkt danach nochmal: Pause verhindert doppeltes Auslösen.
    #expect(runScissors(d, [(far, 5), (near, 5)], start: r.t).fired == 0)
}

@Test func scissorsNeedsTheFullSequence() {
    let far = scissorsPair(dx: 0.6), near = scissorsPair(dx: 0.1)
    // Nur rein–raus: noch nichts.
    #expect(runScissors(ScissorsDetector(), [(far, 5), (near, 5), (far, 5)]).fired == 0)
    // Offene Hände statt Scheren: nichts.
    #expect(runScissors(ScissorsDetector(), [(scissorsPair(dx: 0.6, pose: "open"), 5), (scissorsPair(dx: 0.1, pose: "open"), 5),
                                             (scissorsPair(dx: 0.6, pose: "open"), 5), (scissorsPair(dx: 0.1, pose: "open"), 5)]).fired == 0)
    // Zu lange Pause zwischen den Schritten: von vorn.
    #expect(runScissors(ScissorsDetector(), [(far, 5), (near, 5), ([], 90), (far, 5), (near, 5)]).fired == 0)
}

@Test func scissorsToleratesHiddenHandWhileInterlocked() {
    let far = scissorsPair(dx: 0.6), near = scissorsPair(dx: 0.1)
    let oneHand = [near[0]]
    // Beim Ineinanderschieben sieht Vision kurz nur eine Hand.
    let r = runScissors(ScissorsDetector(), [(far, 5), (near, 1), (oneHand, 5), (far, 5), (near, 1), (oneHand, 2)])
    #expect(r.fired == 1)
}

@Test func websiteAddresses() {
    #expect(WebsiteAddress.url(from: "youtube.com")?.absoluteString == "https://youtube.com")
    #expect(WebsiteAddress.url(from: " https://www.apple.com/de/ ")?.host == "www.apple.com")
    #expect(WebsiteAddress.url(from: "http://localhost:3000")?.port == 3000)
    #expect(WebsiteAddress.url(from: "") == nil)
    #expect(WebsiteAddress.url(from: "kein link") == nil)
    #expect(WebsiteAddress.url(from: "file:///etc/passwd") == nil)
}

// MARK: - Timer, Gedächtnis, Routinen, Rückfragen

@Test func parsesTimers() {
    #expect(CommandParser.parse("Timer 10 Minuten") == .timer(seconds: 600, label: nil))
    #expect(CommandParser.parse("stell einen Timer auf fünf Minuten") == .timer(seconds: 300, label: nil))
    #expect(CommandParser.parse("Timer für eine halbe Stunde") == .timer(seconds: 1800, label: nil))
    #expect(CommandParser.parse("Timer 1 Stunde und 30 Minuten") == .timer(seconds: 5400, label: nil))
    #expect(CommandParser.parse("Timer fünfundzwanzig Sekunden") == .timer(seconds: 25, label: nil))
    #expect(CommandParser.parse("Erinnere mich in 10 Minuten an die Wäsche") == .timer(seconds: 600, label: "die Wäsche"))
    #expect(CommandParser.parse("erinnere mich in einer Viertelstunde, dass ich Mama anrufe")
            == .timer(seconds: 900, label: "ich Mama anrufe"))
    #expect(CommandParser.parse("Timer stoppen") == .timerCancel)
    #expect(CommandParser.parse("Wie lange noch?") == .timerStatus)
    #expect(CommandParser.parse("Weck mich um 7 Uhr 30") == .alarm(TimeOfDay(hour: 7, minute: 30), label: nil))
    #expect(CommandParser.parse("Wecker um halb acht") == .alarm(TimeOfDay(hour: 7, minute: 30), label: nil))
    #expect(CommandParser.parse("Erinnere mich um 17 Uhr an das Training")
            == .alarm(TimeOfDay(hour: 17, minute: 0, flexible: false), label: "das Training"))
    // Nicht abfangen: Erinnerungen für später gehen an Claude (Erinnerungen-App).
    #expect(CommandParser.parse("Erinnere mich morgen an den Zahnarzt") == .ask("Erinnere mich morgen an den Zahnarzt"))
}

@Test func timeOfDayNextDate() {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "Europe/Berlin")!
    let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 14, minute: 0))!
    func hm(_ d: Date) -> (Int, Int, Int) { let c = cal.dateComponents([.day, .hour, .minute], from: d); return (c.day!, c.hour!, c.minute!) }
    #expect(hm(TimeOfDay(hour: 7, minute: 0).nextDate(after: now, calendar: cal)) == (9, 7, 0))      // Wecker: morgen früh
    #expect(hm(TimeOfDay(hour: 5, minute: 0, flexible: true).nextDate(after: now, calendar: cal)) == (8, 17, 0)) // „um 5“ → heute 17 Uhr
    #expect(hm(TimeOfDay(hour: 15, minute: 30).nextDate(after: now, calendar: cal)) == (8, 15, 30))
}

@Test func timeFormats() {
    #expect(TimeFormat.spoken(600) == "10 Minuten")
    #expect(TimeFormat.spoken(60) == "eine Minute")
    #expect(TimeFormat.spoken(5430) == "eine Stunde, 30 Minuten und 30 Sekunden")
    #expect(TimeFormat.clock(582) == "9:42")
    #expect(TimeFormat.clock(3723) == "1:02:03")
}

@Test func parsesMemory() {
    #expect(CommandParser.parse("Merk dir, dass ich vegetarisch esse") == .remember("ich vegetarisch esse"))
    #expect(CommandParser.parse("merk dir bitte mein Lieblingsessen ist Pizza") == .remember("mein Lieblingsessen ist Pizza"))
    #expect(CommandParser.parse("Vergiss das") == .forget(nil))
    #expect(CommandParser.parse("Vergiss, dass ich vegetarisch esse") == .forget("ich vegetarisch esse"))
    #expect(CommandParser.parse("vergiss alles was du über mich weißt") == .forgetAll)
    #expect(CommandParser.parse("vergiss alles") == .newConversation)
    let facts = ["ich wohne in Dresden", "ich esse vegetarisch", "mein Hund heißt Bello"]
    #expect(MemoryParser.bestMatch("dass ich vegetarisch esse", in: facts) == 1)
    #expect(MemoryParser.bestMatch("wie mein Hund heißt", in: facts) == 2)
    #expect(MemoryParser.bestMatch("Fußball", in: facts) == nil)
}

@Test func matchesRoutines() {
    let r = Routine.defaults
    #expect(RoutineMatcher.match("Guten Morgen!", routines: r)?.name == "Guten Morgen")
    #expect(RoutineMatcher.match("guten Morgen Jamie", routines: r)?.name == "Guten Morgen")
    #expect(RoutineMatcher.match("starte die Routine Feierabend", routines: r)?.name == "Feierabend")
    #expect(RoutineMatcher.match("Ich mache Feierabend", routines: r)?.name == "Feierabend")
    #expect(RoutineMatcher.match("wie wird das Wetter morgen früh in Berlin", routines: r) == nil)
    var off = r; off[0].enabled = false
    #expect(RoutineMatcher.match("guten Morgen", routines: off) == nil)
}

@Test func followUpDismissals() {
    #expect(FollowUp.isDismissal("Danke!"))
    #expect(FollowUp.isDismissal("nein, danke"))
    #expect(!FollowUp.isDismissal("und morgen?"))
}

// MARK: - Timer pausieren, Musik

@Test func parsesTimerPause() {
    #expect(CommandParser.parse("pausiere den Timer") == .timerPause)
    #expect(CommandParser.parse("Timer pausieren") == .timerPause)
    #expect(CommandParser.parse("halte den Timer an") == .timerPause)
    #expect(CommandParser.parse("Timer weiter") == .timerResume)
    #expect(CommandParser.parse("setze den Timer fort") == .timerResume)
    #expect(CommandParser.parse("Timer stoppen") == .timerCancel)
}

@Test func parsesMusic() {
    #expect(CommandParser.parse("Spiele California Gurls auf YouTube Music")
            == .playMusic(query: "California Gurls", service: .youtubeMusic))
    #expect(CommandParser.parse("california girl von katy perry auf youtube music")
            == .playMusic(query: "california girl von katy perry", service: .youtubeMusic))
    #expect(CommandParser.parse("spiel mal Bohemian Rhapsody von Queen")
            == .playMusic(query: "Bohemian Rhapsody von Queen", service: nil))
    #expect(CommandParser.parse("spiele das Lied Shape of You auf YouTube ab")
            == .playMusic(query: "Shape of You", service: .youtube))
    #expect(CommandParser.parse("spiel Musik") == .ask("spiel Musik"))
    #expect(CommandParser.parse("spiele Daft Punk auf Spotify") == .ask("spiele Daft Punk auf Spotify"))
    #expect(CommandParser.parse("nächstes Lied") == .media(.next))
    #expect(CommandParser.parse("Musik pausieren") == .media(.pause))
    #expect(CommandParser.parse("spiel weiter") == .media(.resume))
    #expect(CommandParser.parse("Fortsetzen") == .media(.resume))
    #expect(CommandParser.parse("fortsetzen.") == .media(.resume))
    #expect(CommandParser.parse("Wiedergabe fortsetzen") == .media(.resume))
    #expect(CommandParser.parse("pausieren") == .media(.pause))
    #expect(CommandParser.parse("Timer fortsetzen") == .timerResume)   // Timer bleibt Timer
}

@Test func findsYouTubeHit() {
    let html = #"…"adSlotRenderer":{"videoId":"AAAAAAAAAAA"}…"videoRenderer":{"videoId":"F57P9C4SAW4","thumbnail":{},"title":{"runs":[{"text":"Katy Perry - California Gurls (Official Music Video) ft. Snoop Dogg"}]}}…"videoRenderer":{"videoId":"S-fe9T28VLM""#
    #expect(YouTubeResults.firstHit(in: html)
            == YouTubeResults.Hit(videoId: "F57P9C4SAW4", title: "Katy Perry - California Gurls (Official Music Video) ft. Snoop Dogg"))
    #expect(YouTubeResults.firstHit(in: "nichts") == nil)
}

@Test func newTimerIsNotResume() {
    #expect(CommandParser.parse("setz einen Timer auf 5 Minuten") == .timer(seconds: 300, label: nil))
}

@Test func parsesHUDToggle() {
    #expect(CommandParser.parse("HUD ausblenden") == .hud(false))
    #expect(CommandParser.parse("blende die Anzeige aus") == .hud(false))
    #expect(CommandParser.parse("versteck dich") == .hud(false))
    #expect(CommandParser.parse("HUD wieder einblenden") == .hud(true))
    #expect(CommandParser.parse("zeig dich wieder") == .hud(true))
    // Kamerabild bleibt eigener Befehl
    #expect(CommandParser.parse("Kamerabild ausblenden") == .preview(false))
    #expect(CommandParser.parse("Gesten aus") == .gestures(false))
}

// MARK: - Glättung der Handerkennung

@Test func smootherCalmsJitterButFollowsMovement() {
    let s = HandSmoother()
    var t = 0.0
    // Ruhende Hand mit ±0.004 Zittern: geglättet deutlich ruhiger.
    var rawSteps: CGFloat = 0, smoothSteps: CGFloat = 0
    var prev: CGPoint?
    for i in 0..<60 {
        let jitter: CGFloat = i % 2 == 0 ? 0.004 : -0.004
        let out = s.update(makeHand(offset: CGPoint(x: jitter, y: 0)), t: t)!
        if let prev { smoothSteps += abs(out[.indexTip]!.x - prev.x) }
        rawSteps += 0.008
        prev = out[.indexTip]
        t += 1.0 / 25
    }
    #expect(smoothSteps < rawSteps * 0.6)
    // Schnelle Bewegung: nach wenigen Bildern fast am Ziel (kaum Verzögerung).
    var out: HandFrame?
    for _ in 0..<5 {
        out = s.update(makeHand(offset: CGPoint(x: 0.2, y: 0)), t: t)
        t += 1.0 / 25
    }
    #expect(abs(out![.indexTip]!.x - (0.44 + 0.2)) < 0.02)
}

@Test func smootherBridgesShortDropouts() {
    let s = HandSmoother()
    _ = s.update(makeHand(), t: 0)
    #expect(s.update(nil, t: 0.05) != nil)      // ein Bild fehlt → Hand bleibt
    #expect(s.update(nil, t: 0.4) == nil)       // länger weg → wirklich weg
    // Verdecktes Gelenk wird kurz ergänzt und wandert mit der Hand.
    _ = s.update(makeHand(), t: 1)
    var f = makeHand(offset: CGPoint(x: 0.01, y: 0))
    f.points[.thumbTip] = nil
    let out = s.update(f, t: 1.04)!
    #expect(out[.thumbTip] != nil)
    #expect(out[.thumbTip]!.x > 0.30)
}

@Test func smootherTrustsConfidentJointsMore() {
    func step(_ conf: Float) -> CGFloat {
        let s = HandSmoother()
        _ = s.update(makeHand(), t: 0)
        var f = makeHand(offset: CGPoint(x: 0.01, y: 0))
        f.confidence = Dictionary(uniqueKeysWithValues: Joint.allCases.map { ($0, conf) })
        return s.update(f, t: 0.04)![.indexTip]!.x - 0.44
    }
    #expect(step(0.15) < step(0.9))
}

@Test func smootherRestartsOnBigJump() {
    let s = HandSmoother()
    _ = s.update(makeHand(), t: 0)
    let out = s.update(makeHand(offset: CGPoint(x: 0.4, y: 0)), t: 0.04)!
    #expect(abs(out[.wrist]!.x - 0.9) < 0.001)   // andere Hand → sofort dort, nicht hinterhergezogen
}

@Test func pinchStillDetectedWhenHandTiltsForward() {
    // Hand zur Kamera gekippt: Längen in y gestaucht, Breite gleich → Pinch muss trotzdem erkannt werden.
    var f = makeHand(thumb: "pinchIndex")
    for (j, p) in f.points { f.points[j] = CGPoint(x: p.x, y: 0.8 - (0.8 - p.y) * 0.5) }
    #expect(pose(f) == .pinchIndex)
    // Ungekippte Hand: Handgröße bleibt die Handlänge.
    #expect(abs(HandMetrics(makeHand())!.handSize - makeHand().distance(.wrist, .middleMCP)!) < 0.0001)
}

@Test func readsPlayButtonLabels() {
    #expect(PlayButtonLabel.showsPause("Pausieren") == true)
    #expect(PlayButtonLabel.showsPause("Pause (k)") == true)
    #expect(PlayButtonLabel.showsPause("Wiedergeben") == false)
    #expect(PlayButtonLabel.showsPause("Wiedergabe (k)") == false)
    #expect(PlayButtonLabel.showsPause("abspielen") == false)
    #expect(PlayButtonLabel.showsPause("California Gurls abspielen") == nil)   // Playlist-Eintrag, nicht der Player
    #expect(PlayButtonLabel.showsPause("Bookmark this tab") == nil)
}

// MARK: - Plugins

private let blenderPlugin = PluginManifest(
    id: "blender", name: "Blender", apps: ["org.blenderfoundation.blender"],
    commands: [
        PluginCommand(phrases: ["rendern", "render starten"], action: PluginAction(keys: "F12")),
        PluginCommand(phrases: ["gehe zu frame {n}"], action: PluginAction(bridge: "bpy.context.scene.frame_set({n})")),
    ])
private let globalPlugin = PluginManifest(
    id: "global", name: "Global",
    commands: [PluginCommand(phrases: ["rendern"], action: PluginAction(shell: "echo global"))])

@Test func pluginMatchesOnlyInItsApp() {
    #expect(PluginMatcher.match("Rendern bitte!", plugins: [blenderPlugin], frontmost: "org.blenderfoundation.blender")?.command.action.keys == "F12")
    #expect(PluginMatcher.match("Rendern", plugins: [blenderPlugin], frontmost: "com.apple.Safari") == nil)
    #expect(PluginMatcher.match("Wie spät ist es", plugins: [blenderPlugin], frontmost: "org.blenderfoundation.blender") == nil)
}

@Test func appPluginBeatsGlobalPlugin() {
    let m = PluginMatcher.match("rendern", plugins: [globalPlugin, blenderPlugin], frontmost: "org.blenderfoundation.blender")
    #expect(m?.pluginID == "blender")
    #expect(PluginMatcher.match("rendern", plugins: [globalPlugin, blenderPlugin], frontmost: nil)?.pluginID == "global")
}

@Test func pluginCapturesPlaceholders() {
    let m = PluginMatcher.match("Gehe zu Frame fünfundzwanzig", plugins: [blenderPlugin], frontmost: "org.blenderfoundation.blender")
    #expect(m?.values["n"] == "25")
    #expect(m.map { $0.command.action.filled($0.values).bridge } == "bpy.context.scene.frame_set(25)")
}

@Test func parsesPluginManifestJSON() throws {
    let json = #"{"id":"x","apps":["a.b"],"commands":[{"phrases":["hallo"],"action":{"keys":"cmd+s"},"reply":"Gespeichert"}],"gestureKeys":{"zoomIn":"num+"}}"#
    let m = try JSONDecoder().decode(PluginManifest.self, from: Data(json.utf8))
    #expect(m.name == "x")
    #expect(m.commands.first?.reply == "Gespeichert")
    #expect(m.gestureKeys?["zoomIn"] == "num+")
}

@Test func parsesKeyCombos() {
    #expect(KeyCombo.parse("cmd+shift+s") == KeyCombo(modifiers: [.command, .shift], key: .character("s")))
    #expect(KeyCombo.parse("F12") == KeyCombo(modifiers: [], key: .code(111, numericPad: false)))
    #expect(KeyCombo.parse("num+") == KeyCombo(modifiers: [], key: .code(69, numericPad: true)))
    #expect(KeyCombo.parse("ctrl+num1") == KeyCombo(modifiers: [.control], key: .code(83, numericPad: true)))
    #expect(KeyCombo.parse("cmd++") == KeyCombo(modifiers: [.command], key: .character("+")))
    #expect(KeyCombo.parse("hyper+x") == nil)
    #expect(KeyCombo.parseSequence("g x")?.count == 2)
    #expect(KeyCombo.parseSequence("tab") == [KeyCombo(modifiers: [], key: .code(48, numericPad: false))])
}

// MARK: - Pavis KI: Claude oder ChatGPT

@Test func paviAISettingsAreRead() {
    let s = PaviAISettings.parse(Data(#"{"engine":"chatgpt","chatgptModel":"gpt-6.1-sol","claude":"","extra":1}"#.utf8))
    #expect(s.wantsChatGPT && s.chatgptModel == "gpt-6.1-sol" && s.claudeModel == "")
    #expect(PaviAISettings.parse(Data("kaputt".utf8)) == PaviAISettings())
    #expect(PaviAISettings.fileURL.path.hasSuffix("Library/Application Support/Studio/pavi.json"))
}

@Test func paviEngineFallsBack() {
    #expect(PaviEngine.pick(wantsChatGPT: true, claude: true, codex: true) == .chatgpt)
    #expect(PaviEngine.pick(wantsChatGPT: true, claude: true, codex: false) == .claude)
    #expect(PaviEngine.pick(wantsChatGPT: false, claude: false, codex: true) == .chatgpt)
    #expect(PaviEngine.pick(wantsChatGPT: false, claude: false, codex: false) == nil)
}

@Test func codexOutputBecomesPaviEvents() {
    #expect(CodexStreamParser.parse(line: #"{"type":"thread.started","thread_id":"t1"}"#) == [.sessionStarted(id: "t1")])
    #expect(CodexStreamParser.parse(line: #"{"type":"item.completed","item":{"type":"agent_message","text":"Es ist zwölf Uhr."}}"#)
            == [.assistantText("Es ist zwölf Uhr.")])
    #expect(CodexStreamParser.parse(line: #"{"type":"item.started","item":{"type":"command_execution","command":"date"}}"#) == [.toolUse(name: "Befehl")])
    #expect(CodexStreamParser.parse(line: #"{"type":"turn.completed","usage":{}}"#) == [.result(text: "", sessionId: nil, isError: false)])
    #expect(CodexStreamParser.parse(line: #"{"type":"turn.failed","error":{"message":"nope"}}"#) == [.result(text: "nope", sessionId: nil, isError: true)])
    #expect(CodexStreamParser.parse(line: "kein json").isEmpty)
}

@Test func codexArguments() {
    let a = CodexStreamParser.arguments(systemPrompt: "Du bist \"Pavi\"", model: "gpt-6.1-sol", extraDirs: ["/tmp/x"],
                                        fullAccess: false, web: true, resume: "t1")
    #expect(a.first == "exec" && a.last == "-")
    #expect(a.contains("workspace-write") && a.contains("/tmp/x") && !a.contains("--dangerously-bypass-approvals-and-sandbox"))
    #expect(a.contains(#"developer_instructions="Du bist \"Pavi\"""#))
    #expect(a.contains("web_search=\"live\""))
    #expect(Array(a.suffix(3)) == ["resume", "t1", "-"])
    let full = CodexStreamParser.arguments(systemPrompt: "x", model: "chatgpt", extraDirs: [], fullAccess: true, web: false, resume: nil)
    #expect(full.contains("--dangerously-bypass-approvals-and-sandbox") && !full.contains("--model") && !full.contains("--sandbox"))
}
