import CoreGraphics
import Foundation

public enum MouseButton: Sendable { case left, right }

public enum SystemAction: Sendable, Equatable {
    case spaceLeft       // Schreibtisch links (⌃←)
    case spaceRight      // Schreibtisch rechts (⌃→)
    case missionControl  // ⌃↑
    case zoomIn          // ⌘+
    case zoomOut         // ⌘−
}

/// Ziel der Gesten-Engine. In der App: echte Maus-/Tastaturereignisse. In Tests: ein Recorder.
public protocol InputSink: AnyObject {
    /// Aktuelle Zeigerposition in globalen Bildschirmkoordinaten (Ursprung oben links).
    var cursorPosition: CGPoint { get }
    func moveCursor(to point: CGPoint, dragging: Bool)
    func mouseDown(_ button: MouseButton, at point: CGPoint, clickCount: Int)
    func mouseUp(_ button: MouseButton, at point: CGPoint, clickCount: Int)
    func scroll(dx: Int32, dy: Int32)
    func perform(_ action: SystemAction)
    func activateVoice()
}

/// Einzeln abschaltbare Gesten.
public enum GestureFeature: String, CaseIterable, Sendable {
    case move, click, drag, rightClick, scroll, zoom, spaces, missionControl, voice, website

    public var label: String {
        switch self {
        case .move: "✋ Zeiger bewegen"
        case .click: "👌 Klicken (Daumen + Zeigefinger)"
        case .drag: "Ziehen (Klick halten + bewegen)"
        case .rightClick: "Rechtsklick (Daumen + Mittelfinger)"
        case .scroll: "✌️ Scrollen"
        case .spaces: "🖐 Schreibtisch wechseln (seitlich wischen)"
        case .missionControl: "🖐 Mission Control (nach oben wischen)"
        case .voice: "🤙 Assistent-Geste"
        case .zoom: "🤏 Zoom (Daumen–Zeigefinger spreizen)"
        case .website: "✌️✌️ Website öffnen (Scheren rein–raus–rein)"
        }
    }
}

public struct GestureConfig: Sendable, Equatable {
    /// Bereich aller Bildschirme in globalen Koordinaten.
    public var screenBounds: CGRect = CGRect(x: 0, y: 0, width: 1440, height: 900)
    /// Welcher Anteil der Kamerabreite der vollen Bildschirmbreite entspricht (kleiner = schneller).
    public var activeArea: CGFloat = 0.45
    /// 1€-Filter: kleiner = ruhiger, aber träger.
    public var minCutoff: Double = 0.8
    public var beta: Double = 0.004
    /// Scroll-Verstärkung (1 = Hand bewegt Inhalt so weit wie den Zeiger).
    public var scrollSpeed: Double = 1.6
    public var invertScroll: Bool = false
    /// Ausgeschaltete Gesten.
    public var disabled: Set<GestureFeature> = []
    public func allows(_ f: GestureFeature) -> Bool { !disabled.contains(f) }
    /// Ab so vielen Pixeln Bewegung wird ein gehaltener Pinch zum Ziehen.
    public var dragThreshold: CGFloat = 28
    public var thresholds = PoseThresholds()

    public init() {}
}

/// Für die Anzeige im HUD.
public struct GestureStatus: Sendable, Equatable {
    public var handVisible: Bool
    public var pose: Pose?
    public var rawPose: Pose?
    public var dragging: Bool
    public var metrics: HandMetrics?

    public init(handVisible: Bool, pose: Pose?, rawPose: Pose?, dragging: Bool, metrics: HandMetrics?) {
        self.handVisible = handVisible
        self.pose = pose
        self.rawPose = rawPose
        self.dragging = dragging
        self.metrics = metrics
    }

    public static let none = GestureStatus(handVisible: false, pose: nil, rawPose: nil, dragging: false, metrics: nil)
}

/// Zustandsmaschine: macht aus Handbildern Maus-, Scroll- und Systemaktionen.
/// Nicht threadsicher – immer von derselben Queue aufrufen.
public final class GestureEngine {
    public var config: GestureConfig {
        didSet { filter.set(minCutoff: config.minCutoff, beta: config.beta) }
    }
    public weak var sink: InputSink?

    private var filter: OneEuroFilter2D
    private(set) public var stablePose: Pose?
    private var candidate: Pose?
    private var candidateCount = 0

    private var offset: CGPoint?          // nil → beim nächsten Bewegen neu synchronisieren
    private var lastTarget: CGPoint?
    private var lastHandTime: Double?
    private var aspect: CGFloat = 4.0 / 3.0

    private struct LeftPinch { var start: Double; var cursor: CGPoint; var mapped: CGPoint; var dragging: Bool; var clickCount: Int }
    private var leftPinch: LeftPinch?
    private var lastUp: (t: Double, pos: CGPoint, count: Int)?

    private var scrollPrev: CGPoint?
    private var scrollRemainder = CGPoint.zero

    private var phoneStart: Double?

    private var zoomBase: CGFloat?
    private var lastZoom: Double = -100
    /// Nach dem Zoomen kurz keine Klicks: die Hand schließt sich dabei oft bis zum Pinch.
    private var noClickUntil: Double = -100
    private var lastMetrics: HandMetrics?
    /// Abstand Daumen–Zeigefinger (relativ), um den sich die Hand für einen Zoomschritt öffnen/schließen muss.
    public static let zoomStep: CGFloat = 0.16
    private var lastVoice: Double = -100

    private struct Sample { var t: Double; var palm: CGPoint; var cursor: CGPoint; var pose: Pose }
    private var history: [Sample] = []
    private var lastSwipe: Double = -100

    public static let voiceHoldTime = 0.6
    public static let lostGrace = 0.3

    public init(config: GestureConfig = GestureConfig()) {
        self.config = config
        self.filter = OneEuroFilter2D(minCutoff: config.minCutoff, beta: config.beta)
    }

    // MARK: - Hauptschleife

    @discardableResult
    public func update(_ frame: HandFrame?, t: Double) -> GestureStatus {
        guard let frame, let m = HandMetrics(frame) else {
            handMissing(t: t)
            return GestureStatus(handVisible: false, pose: stablePose, rawPose: nil, dragging: leftPinch?.dragging ?? false, metrics: nil)
        }
        lastHandTime = t

        lastMetrics = m
        var raw = PoseClassifier.classify(m,
                                          pinchIndexActive: stablePose == .pinchIndex,
                                          pinchMiddleActive: stablePose == .pinchMiddle,
                                          zoomActive: stablePose == .zoom,
                                          t: config.thresholds)
        if raw == .zoom && !config.allows(.zoom) { raw = .pointer }
        aspect = max(frame.aspect, 0.5)
        let mapped = map(m.palm)
        let f = filter.filter(CGPointLike(x: mapped.x, y: mapped.y), t: t)
        let smooth = CGPoint(x: f.x, y: f.y)

        debounce(raw, t: t, smooth: smooth)
        perFrame(t: t, smooth: smooth, palm: m.palm)

        return GestureStatus(handVisible: true, pose: stablePose, rawPose: raw, dragging: leftPinch?.dragging ?? false, metrics: m)
    }

    /// Alles loslassen (z. B. wenn die Gestensteuerung ausgeschaltet wird).
    public func reset() {
        if let lp = leftPinch {
            sink?.mouseUp(.left, at: lastTarget ?? lp.cursor, clickCount: lp.clickCount)
        }
        leftPinch = nil
        stablePose = nil
        candidate = nil
        candidateCount = 0
        offset = nil
        lastTarget = nil
        scrollPrev = nil
        phoneStart = nil
        history.removeAll()
        filter.reset()
    }

    // MARK: - Intern

    private func map(_ palm: CGPoint) -> CGPoint {
        // Relativ-Abbildung: gleiche Handbewegung → gleich weiter Zeigerweg in x und y.
        // Bildkoordinaten sind je Achse auf 0…1 normiert, deshalb y mit 1/Seitenverhältnis skalieren.
        let gain = config.screenBounds.width / max(config.activeArea, 0.1)
        return CGPoint(x: palm.x * gain, y: palm.y * gain / aspect)
    }

    private func handMissing(t: Double) {
        guard let last = lastHandTime else { return }
        if t - last > Self.lostGrace {
            reset()
            lastHandTime = nil
        }
    }

    private func debounce(_ raw: Pose, t: Double, smooth: CGPoint) {
        guard let current = stablePose else {
            transition(from: nil, to: raw, t: t, smooth: smooth)
            return
        }
        if raw == current {
            candidate = nil
            candidateCount = 0
            return
        }
        if raw == candidate {
            candidateCount += 1
        } else {
            candidate = raw
            candidateCount = 1
        }
        // Klicks reagieren schneller als Modiwechsel.
        let needed = (raw == .pinchIndex || raw == .pinchMiddle || current == .pinchIndex) ? 2 : 3
        if candidateCount >= needed {
            candidate = nil
            candidateCount = 0
            transition(from: current, to: raw, t: t, smooth: smooth)
        }
    }

    private func transition(from old: Pose?, to new: Pose, t: Double, smooth: CGPoint) {
        guard old != new else { return }
        // Den Zustand anpassen, als wäre die Pose schon gewechselt, bevor Ereignisse rausgehen.
        switch old {
        case .pinchIndex:
            if let lp = leftPinch {
                let pos = lp.dragging ? (lastTarget ?? lp.cursor) : lp.cursor
                sink?.mouseUp(.left, at: pos, clickCount: lp.clickCount)
                lastUp = (t, pos, lp.clickCount)
            }
            leftPinch = nil
            offset = nil
        case .victory:
            scrollPrev = nil
            offset = nil
        case .fist, .pinchMiddle:
            offset = nil
        case .phone:
            phoneStart = nil
            offset = nil
        case .zoom:
            zoomBase = nil
            offset = nil
            noClickUntil = t + 0.8
        default:
            break
        }
        stablePose = new

        // Eine Hand, die gerade erst auftaucht, soll nicht sofort klicken.
        guard old != nil else {
            if new == .phone { phoneStart = t }
            if new == .zoom { zoomBase = lastMetrics?.thumbIndex }
            if new == .victory { scrollPrev = smooth }
            return
        }

        switch new {
        case .pinchIndex:
            // Beim Herauszoomen schließt sich die Hand zum Pinch – das ist kein Klick.
            guard config.allows(.click), old != .zoom, t >= noClickUntil, let sink else { return }
            let pos = sink.cursorPosition
            var count = 1
            if let up = lastUp, t - up.t < 0.45, hypot(pos.x - up.pos.x, pos.y - up.pos.y) < 12 {
                count = min(up.count + 1, 3)
            }
            sink.mouseDown(.left, at: pos, clickCount: count)
            leftPinch = LeftPinch(start: t, cursor: pos, mapped: smooth, dragging: false, clickCount: count)
        case .pinchMiddle:
            guard config.allows(.rightClick), let sink else { return }
            let pos = sink.cursorPosition
            sink.mouseDown(.right, at: pos, clickCount: 1)
            sink.mouseUp(.right, at: pos, clickCount: 1)
        case .victory:
            scrollPrev = smooth
            scrollRemainder = .zero
        case .phone:
            phoneStart = t
        case .zoom:
            zoomBase = lastMetrics?.thumbIndex
        default:
            break
        }
    }

    private func perFrame(t: Double, smooth: CGPoint, palm: CGPoint) {
        guard let pose = stablePose else { return }
        switch pose {
        case .pointer, .openPalm:
            if config.allows(.move) { move(to: smooth, dragging: false) }
            if pose == .openPalm && (config.allows(.spaces) || config.allows(.missionControl)) {
                detectSwipe(t: t, palm: palm)
            }
        case .pinchIndex:
            guard var lp = leftPinch else { return }
            if !lp.dragging && config.allows(.drag) {
                let moved = hypot(smooth.x - lp.mapped.x, smooth.y - lp.mapped.y)
                if t - lp.start > 0.12 && moved > config.dragThreshold {
                    lp.dragging = true
                    // Ohne Sprung vom Klickpunkt aus weiterziehen.
                    offset = CGPoint(x: lp.cursor.x - lp.mapped.x, y: lp.cursor.y - lp.mapped.y)
                    leftPinch = lp
                }
            }
            if lp.dragging {
                move(to: smooth, dragging: true)
            }
        case .victory:
            guard config.allows(.scroll) else { break }
            guard let prev = scrollPrev else { scrollPrev = smooth; return }
            let sign: CGFloat = config.invertScroll ? -1 : 1
            let dy = (smooth.y - prev.y) * CGFloat(config.scrollSpeed) * sign + scrollRemainder.y
            let dx = (smooth.x - prev.x) * CGFloat(config.scrollSpeed) * sign + scrollRemainder.x
            let iy = dy.rounded(.towardZero)
            let ix = dx.rounded(.towardZero)
            scrollRemainder = CGPoint(x: dx - ix, y: dy - iy)
            if iy != 0 || ix != 0 {
                sink?.scroll(dx: Int32(clamping: Int(ix)), dy: Int32(clamping: Int(iy)))
            }
            scrollPrev = smooth
        case .phone:
            if config.allows(.voice), let s = phoneStart, t - s >= Self.voiceHoldTime, t - lastVoice > 2.5 {
                lastVoice = t
                sink?.activateVoice()
            }
        case .zoom:
            guard let base = zoomBase, let gap = lastMetrics?.thumbIndex, t - lastZoom > 0.12 else { break }
            if gap - base > Self.zoomStep {
                zoomBase = base + Self.zoomStep
                lastZoom = t
                sink?.perform(.zoomIn)
            } else if base - gap > Self.zoomStep {
                zoomBase = base - Self.zoomStep
                lastZoom = t
                sink?.perform(.zoomOut)
            }
        case .fist, .pinchMiddle:
            break // Zeiger bleibt stehen
        }

        // Verlauf für Wischgesten
        history.append(Sample(t: t, palm: palm, cursor: lastTarget ?? sink?.cursorPosition ?? .zero, pose: pose))
        history.removeAll { t - $0.t > 0.4 }
    }

    private func move(to smooth: CGPoint, dragging: Bool) {
        guard let sink else { return }
        if offset == nil {
            let c = sink.cursorPosition
            offset = CGPoint(x: c.x - smooth.x, y: c.y - smooth.y)
        }
        guard let off = offset else { return }
        var target = CGPoint(x: smooth.x + off.x, y: smooth.y + off.y)
        let b = config.screenBounds
        let clamped = CGPoint(x: min(max(target.x, b.minX), b.maxX - 1),
                              y: min(max(target.y, b.minY), b.maxY - 1))
        if clamped != target {
            // Wie eine echte Maus am Rand: Überschuss verwerfen.
            offset = CGPoint(x: clamped.x - smooth.x, y: clamped.y - smooth.y)
            target = clamped
        }
        if let last = lastTarget, hypot(target.x - last.x, target.y - last.y) < 0.5 { return }
        lastTarget = target
        sink.moveCursor(to: target, dragging: dragging)
    }

    private func detectSwipe(t: Double, palm: CGPoint) {
        guard t - lastSwipe > 1.0,
              let start = history.first(where: { $0.pose == .openPalm && t - $0.t <= 0.35 }) else { return }
        let dx = palm.x - start.palm.x
        let dy = palm.y - start.palm.y
        var action: SystemAction?
        if abs(dx) > 0.2 && abs(dx) > 2 * abs(dy) && config.allows(.spaces) {
            // Wie auf dem Trackpad: nach links wischen → Schreibtisch rechts.
            action = dx < 0 ? .spaceRight : .spaceLeft
        } else if dy < -0.2 && abs(dy) > 2 * abs(dx) && config.allows(.missionControl) {
            action = .missionControl
        }
        guard let action else { return }
        lastSwipe = t
        // Zeiger dorthin zurück, wo er vor dem Wischen war.
        sink?.moveCursor(to: start.cursor, dragging: false)
        lastTarget = start.cursor
        offset = nil
        history.removeAll()
        sink?.perform(action)
    }
}
