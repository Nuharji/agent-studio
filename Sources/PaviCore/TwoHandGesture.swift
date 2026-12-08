import CoreGraphics
import Foundation

/// Zwei-Hand-Geste „Scheren“: beide Hände ✌️, ineinanderschieben → auseinanderziehen → wieder ineinander.
/// Löst danach einmal aus (z. B. eine Website öffnen).
public final class ScissorsDetector {
    public enum Stage: Int, Sendable {
        case idle      // nichts erkannt
        case ready     // zwei Scheren im Bild
        case firstIn   // 1. Mal ineinander
        case out       // auseinandergezogen
    }

    /// Abstand der Scherenspitzen (relativ zur Handgröße), ab dem die Hände als „ineinander“ gelten …
    public var nearGap: CGFloat = 1.1
    /// … und ab dem sie als „auseinander“ gelten.
    public var farGap: CGFloat = 2.4
    /// So lange darf ein Schritt höchstens dauern.
    public var stepTimeout: Double = 2.0
    /// Nach dem Auslösen so lange Pause.
    public var cooldown: Double = 2.0

    public private(set) var stage: Stage = .idle
    private var lastStep = 0.0
    private var lastTwoHands = -100.0
    private var lastGap: CGFloat = .infinity
    private var cooldownUntil = -100.0
    private var readyFrames = 0

    public init() {}

    /// Soll die Ein-Hand-Steuerung gerade pausieren (Geste läuft oder hat gerade ausgelöst)?
    public func holdsHands(at t: Double) -> Bool { stage != .idle || t < cooldownUntil }

    public func reset() {
        stage = .idle
        readyFrames = 0
        lastGap = .infinity
    }

    /// - Returns: true genau in dem Bild, in dem die Geste vollständig ist.
    public func update(hands: [HandFrame], t: Double, thresholds: PoseThresholds = PoseThresholds()) -> Bool {
        if t < cooldownUntil { stage = .idle; readyFrames = 0; return false }
        if stage != .idle && t - lastStep > stepTimeout { reset() }

        let pair = Self.measure(hands, thresholds: thresholds)
        var near = false
        var far = false
        if let p = pair {
            lastTwoHands = t
            lastGap = p.gap
            near = p.gap < nearGap
            far = p.gap > farGap && p.bothScissors
        } else if t - lastTwoHands < 0.5 && lastGap < nearGap * 1.6 {
            // Ineinandergeschobene Hände verdecken sich oft – Vision sieht dann kurz nur eine.
            near = true
        }

        switch stage {
        case .idle:
            if pair?.bothScissors == true {
                readyFrames += 1
                if readyFrames >= 3 { stage = .ready; lastStep = t }
            } else {
                readyFrames = 0
            }
        case .ready:
            if near { stage = .firstIn; lastStep = t }
            else if pair?.bothScissors == true { lastStep = t }
        case .firstIn:
            if far { stage = .out; lastStep = t }
            else if near { lastStep = t }
        case .out:
            if near {
                reset()
                cooldownUntil = t + cooldown
                return true
            } else if far {
                lastStep = t
            }
        }
        return false
    }

    struct Pair { var gap: CGFloat; var bothScissors: Bool }

    /// Abstand der beiden Scherenspitzen (Mitte von Zeige- und Mittelfingerspitze) relativ zur Handgröße.
    static func measure(_ hands: [HandFrame], thresholds: PoseThresholds) -> Pair? {
        guard hands.count >= 2 else { return nil }
        let a = hands[0], b = hands[1]
        guard let ma = HandMetrics(a), let mb = HandMetrics(b),
              let ta = scissorTip(a), let tb = scissorTip(b) else { return nil }
        let dx = (ta.x - tb.x) * a.aspect
        let dy = ta.y - tb.y
        let size = (ma.handSize + mb.handSize) / 2
        guard size > 0 else { return nil }
        let isScissors = { (m: HandMetrics) in PoseClassifier.classify(m, t: thresholds) == .victory }
        return Pair(gap: (dx * dx + dy * dy).squareRoot() / size, bothScissors: isScissors(ma) && isScissors(mb))
    }

    static func scissorTip(_ f: HandFrame) -> CGPoint? {
        let i = f[.indexTip] ?? f[.indexDIP]
        let m = f[.middleTip] ?? f[.middleDIP]
        guard let i, let m else { return nil }
        return CGPoint(x: (i.x + m.x) / 2, y: (i.y + m.y) / 2)
    }
}

/// Macht aus einer Eingabe wie „youtube.com“ eine aufrufbare Adresse.
public enum WebsiteAddress {
    public static func url(from input: String) -> URL? {
        var s = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, !s.contains(" ") else { return nil }
        if !s.contains("://") { s = "https://" + s }
        guard let url = URL(string: s), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = url.host, host.contains(".") || host == "localhost" else { return nil }
        return url
    }
}
