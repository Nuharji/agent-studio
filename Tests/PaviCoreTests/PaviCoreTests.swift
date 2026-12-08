import CoreGraphics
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
    #expect(CommandParser.parse("Mach die Musik aus") == .ask("Mach die Musik aus"))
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
