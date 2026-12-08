import CoreGraphics
import Foundation

/// Schritte der Gesten-Kalibrierung.
public enum CalibrationStep: String, CaseIterable, Sendable {
    case open, fist, pinch, phone

    public var instruction: String {
        switch self {
        case .open: "Halte die offene Hand in die Kamera – alle Finger gestreckt."
        case .fist: "Mach eine Faust."
        case .pinch: "Daumen und Zeigefinger zusammen – wie beim Klicken – und halten."
        case .phone: "🤙 Daumen und kleinen Finger abspreizen, die anderen Finger einklappen."
        }
    }

    public var title: String {
        switch self {
        case .open: "Offene Hand"
        case .fist: "Faust"
        case .pinch: "Klick-Geste"
        case .phone: "Telefon-Geste"
        }
    }
}

public struct CalibrationResult: Sendable, Equatable {
    public var thresholds: PoseThresholds
    /// Kurze Beschreibung, was angepasst wurde.
    public var notes: [String]
}

/// Errechnet aus Messungen deiner Hand passende Schwellwerte für die Gestenerkennung.
public enum Calibrator {
    public static let minSamples = 10

    static func median(_ xs: [CGFloat]) -> CGFloat? {
        guard !xs.isEmpty else { return nil }
        let s = xs.sorted()
        return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
    }

    public static func calibrate(_ samples: [CalibrationStep: [HandMetrics]],
                                 base: PoseThresholds = PoseThresholds()) -> CalibrationResult? {
        guard CalibrationStep.allCases.allSatisfy({ (samples[$0]?.count ?? 0) >= minSamples }),
              let open = samples[.open], let fist = samples[.fist],
              let pinch = samples[.pinch], let phone = samples[.phone] else { return nil }
        var t = base
        var notes: [String] = []

        // Gestreckt vs. eingerollt
        let openReach = Finger.allCases.compactMap { f in median(open.compactMap { $0.reach[f] }) }
        let fistReach = Finger.allCases.compactMap { f in median(fist.compactMap { $0.reach[f] }) }
        if let e = openReach.min(), let f = fistReach.max(), e - f >= 0.15 {
            t.folded = f + 0.35 * (e - f)
            t.extended = f + 0.65 * (e - f)
            notes.append(String(format: "Finger: eingerollt < %.2f, gestreckt > %.2f", t.folded, t.extended))
        } else {
            notes.append("Finger: Offene Hand und Faust waren schlecht zu unterscheiden – Standardwerte bleiben.")
        }

        // Klick-Abstand
        if let p = median(pinch.map(\.thumbIndex)), let o = median(open.map(\.thumbIndex)), o - p >= 0.2 {
            t.pinchEnter = min(max(p + 0.35 * (o - p), 0.15), 0.55)
            t.pinchExit = min(t.pinchEnter + 0.1, o - 0.05)
            notes.append(String(format: "Klick: ab Abstand %.2f", t.pinchEnter))
        } else {
            notes.append("Klick: Abstand war nicht eindeutig – Standardwert bleibt.")
        }

        // Abgespreizter Daumen
        if let up = median(phone.map(\.thumbOut)), let down = median(fist.map(\.thumbOut)), up - down >= 0.15 {
            t.thumbOut = (up + down) / 2
            notes.append(String(format: "Daumen abgespreizt ab %.2f", t.thumbOut))
        } else {
            notes.append("Daumen: nicht eindeutig – Standardwert bleibt.")
        }
        return CalibrationResult(thresholds: t, notes: notes)
    }
}
