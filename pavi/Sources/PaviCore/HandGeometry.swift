import CoreGraphics
import Foundation

/// Gelenke einer Hand (entspricht Apples Vision-Handgelenken).
public enum Joint: String, CaseIterable, Sendable {
    case wrist
    case thumbCMC, thumbMP, thumbIP, thumbTip
    case indexMCP, indexPIP, indexDIP, indexTip
    case middleMCP, middlePIP, middleDIP, middleTip
    case ringMCP, ringPIP, ringDIP, ringTip
    case littleMCP, littlePIP, littleDIP, littleTip
}

public enum Finger: CaseIterable, Sendable {
    case index, middle, ring, little

    var mcp: Joint { switch self { case .index: .indexMCP; case .middle: .middleMCP; case .ring: .ringMCP; case .little: .littleMCP } }
    var pip: Joint { switch self { case .index: .indexPIP; case .middle: .middlePIP; case .ring: .ringPIP; case .little: .littlePIP } }
    var dip: Joint { switch self { case .index: .indexDIP; case .middle: .middleDIP; case .ring: .ringDIP; case .little: .littleDIP } }
    var tip: Joint { switch self { case .index: .indexTip; case .middle: .middleTip; case .ring: .ringTip; case .little: .littleTip } }
}

/// Eine erkannte Hand in "Nutzer-Sicht"-Koordinaten:
/// x wächst nach rechts (aus Sicht der Person vor der Kamera, also gespiegelt),
/// y wächst nach unten, beide normiert auf 0...1 bezogen auf das Kamerabild.
public struct HandFrame: Sendable {
    public var points: [Joint: CGPoint]
    /// Breite / Höhe des Kamerabilds, damit Abstände in x und y vergleichbar sind.
    public var aspect: CGFloat
    /// Sicherheit der Erkennung je Gelenk (0…1); fehlt ein Eintrag, gilt das Gelenk als sicher.
    public var confidence: [Joint: Float] = [:]

    public init(points: [Joint: CGPoint], aspect: CGFloat, confidence: [Joint: Float] = [:]) {
        self.points = points
        self.aspect = aspect
        self.confidence = confidence
    }

    public subscript(_ j: Joint) -> CGPoint? { points[j] }

    /// Abstand in "Bildhöhen-Einheiten" (x wird mit dem Seitenverhältnis skaliert).
    public func distance(_ a: Joint, _ b: Joint) -> CGFloat? {
        guard let p = points[a], let q = points[b] else { return nil }
        let dx = (p.x - q.x) * aspect
        let dy = p.y - q.y
        return (dx * dx + dy * dy).squareRoot()
    }
}

/// Abgeleitete, von der Handgröße unabhängige Kennzahlen.
public struct HandMetrics: Sendable, Equatable {
    /// Handflächenmitte (normiert, Nutzer-Sicht). Bleibt beim Pinchen stabil.
    public var palm: CGPoint
    /// Handgröße: Abstand Handgelenk → Mittelfinger-Grundgelenk
    /// (bzw. aus der Handbreite geschätzt, wenn die Hand zur Kamera gekippt ist).
    public var handSize: CGFloat
    /// Krümmung je Finger: Abstand(Handgelenk, Spitze) / Abstand(Handgelenk, Grundgelenk).
    /// Gestreckt ≈ 1.7–2.0, eingerollt ≈ 0.8–1.15.
    public var reach: [Finger: CGFloat]
    /// Abstand Daumenspitze ↔ Zeigefingerspitze relativ zur Handgröße.
    public var thumbIndex: CGFloat
    /// Abstand Daumenspitze ↔ Mittelfingerspitze relativ zur Handgröße.
    public var thumbMiddle: CGFloat
    /// Wie weit der Daumen von der Hand absteht (Daumenspitze ↔ Zeigefinger-Grundgelenk).
    public var thumbOut: CGFloat

    public init(palm: CGPoint, handSize: CGFloat, reach: [Finger: CGFloat], thumbIndex: CGFloat, thumbMiddle: CGFloat, thumbOut: CGFloat) {
        self.palm = palm
        self.handSize = handSize
        self.reach = reach
        self.thumbIndex = thumbIndex
        self.thumbMiddle = thumbMiddle
        self.thumbOut = thumbOut
    }

    public init?(_ f: HandFrame) {
        guard let wrist = f[.wrist], let iM = f[.indexMCP], let mM = f[.middleMCP], let lM = f[.littleMCP],
              let length = f.distance(.wrist, .middleMCP) else { return nil }
        // Kippt die Hand nach vorn, wird die Handlänge im Bild kürzer, die Breite (Zeige- ↔ kleiner Finger) kaum.
        // Ohne Ausgleich würden Pinch-Abstände dann zu groß wirken und Klicks nicht erkannt.
        let size = max(length, (f.distance(.indexMCP, .littleMCP) ?? 0) * 1.4)
        guard size > 0.01 else { return nil }
        var reach: [Finger: CGFloat] = [:]
        for finger in Finger.allCases {
            // Fehlt die Spitze (z. B. verdeckt), nimm das nächstbeste Gelenk.
            let tip: Joint = f[finger.tip] != nil ? finger.tip : (f[finger.dip] != nil ? finger.dip : finger.pip)
            guard let dTip = f.distance(.wrist, tip), let dMcp = f.distance(.wrist, finger.mcp), dMcp > 0.001 else { return nil }
            reach[finger] = dTip / dMcp
        }
        guard let ti = f.distance(.thumbTip, .indexTip),
              let tm = f.distance(.thumbTip, .middleTip),
              let to = f.distance(.thumbTip, .indexMCP) else { return nil }
        self.palm = CGPoint(x: (wrist.x + iM.x + mM.x + lM.x) / 4, y: (wrist.y + iM.y + mM.y + lM.y) / 4)
        self.handSize = size
        self.reach = reach
        self.thumbIndex = ti / size
        self.thumbMiddle = tm / size
        self.thumbOut = to / size
    }
}

/// Erkannte Handhaltung eines einzelnen Bildes.
public enum Pose: String, Sendable, CaseIterable {
    case pointer      // normale Hand → Zeiger bewegen
    case openPalm     // alle Finger gestreckt (für Wischgesten)
    case fist         // Faust → Zeiger einfrieren
    case pinchIndex   // Daumen + Zeigefinger → Linksklick / Ziehen
    case pinchMiddle  // Daumen + Mittelfinger → Rechtsklick
    case victory      // Zeige- + Mittelfinger → Scrollen
    case phone        // 🤙 Daumen + kleiner Finger → Sprachassistent
    case zoom         // „L“: Daumen + Zeigefinger gespreizt → Abstand ändern = Zoom

    public var label: String {
        switch self {
        case .pointer: "Zeiger"
        case .openPalm: "Offene Hand"
        case .fist: "Faust (Pause)"
        case .pinchIndex: "Klick"
        case .pinchMiddle: "Rechtsklick"
        case .victory: "Scrollen"
        case .phone: "🤙 Assistent"
        case .zoom: "Zoom"
        }
    }
}

public struct PoseThresholds: Sendable, Equatable {
    /// reach darüber → Finger gestreckt
    public var extended: CGFloat = 1.45
    /// reach darunter → Finger eingerollt
    public var folded: CGFloat = 1.22
    /// Pinch beginnt unter diesem Abstand (relativ zur Handgröße) …
    public var pinchEnter: CGFloat = 0.30
    /// … und endet erst über diesem (Hysterese gegen Flackern).
    public var pinchExit: CGFloat = 0.42
    /// Daumen gilt als abgespreizt über diesem Wert.
    public var thumbOut: CGFloat = 0.62

    public init() {}
}

public enum PoseClassifier {
    public static func classify(_ m: HandMetrics,
                                pinchIndexActive: Bool = false,
                                pinchMiddleActive: Bool = false,
                                zoomActive: Bool = false,
                                t: PoseThresholds = PoseThresholds()) -> Pose {
        func r(_ f: Finger) -> CGFloat { m.reach[f] ?? 0 }
        func ext(_ f: Finger) -> Bool { r(f) > t.extended }
        func fold(_ f: Finger) -> Bool { r(f) < t.folded }

        let isFist = Finger.allCases.allSatisfy(fold)

        if !isFist {
            // Pinch zuerst prüfen; der Zeigefinger darf dabei nicht ganz eingerollt sein.
            let piThreshold = pinchIndexActive ? t.pinchExit : t.pinchEnter
            if m.thumbIndex < piThreshold && r(.index) > t.folded - 0.1 {
                return .pinchIndex
            }
            let pmThreshold = pinchMiddleActive ? t.pinchExit : t.pinchEnter
            if m.thumbMiddle < pmThreshold && m.thumbIndex > t.pinchExit && r(.middle) > t.folded - 0.1 {
                return .pinchMiddle
            }
        }
        if isFist { return .fist }
        if fold(.index) && fold(.middle) && fold(.ring) && ext(.little) && m.thumbOut > t.thumbOut {
            return .phone
        }
        if ext(.index) && ext(.middle) && fold(.ring) && fold(.little) {
            return .victory
        }
        if Finger.allCases.allSatisfy(ext) {
            return .openPalm
        }
        // Zoom: einmal aktiv, bleibt er es auch beim Schließen der Hand (bis kurz vor dem Pinch).
        let zoomThumb = zoomActive ? t.thumbOut * 0.5 : t.thumbOut
        let zoomGap = zoomActive ? t.pinchEnter + 0.05 : t.pinchExit
        if ext(.index) && fold(.middle) && fold(.ring) && fold(.little)
            && m.thumbOut > zoomThumb && m.thumbIndex > zoomGap {
            return .zoom
        }
        return .pointer
    }
}
