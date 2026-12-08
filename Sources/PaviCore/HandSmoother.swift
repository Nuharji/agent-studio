import CoreGraphics
import Foundation

/// Beruhigt die Handerkennung, bevor Posen erkannt werden:
/// - glättet jedes Gelenk leicht (1€-Filter: kaum Verzögerung bei schneller Bewegung),
/// - vertraut unsicheren Gelenken weniger (sie wackeln am meisten),
/// - ergänzt kurz verdeckte Gelenke aus dem letzten Bild (mitbewegt mit der Handfläche),
/// - überbrückt einzelne Bilder ohne Hand, statt die Hand sofort „verschwinden“ zu lassen.
/// Nicht threadsicher – immer von derselben Queue aufrufen.
public final class HandSmoother {
    /// Grenzfrequenz in Ruhe (Hz): höher = weniger Glättung.
    public var minCutoff: Double = 2.5
    /// Wie stark schnelle Bewegung die Glättung abschaltet (pro Bildhöhe/s).
    public var beta: Double = 4
    /// So lange (s) wird die letzte Hand gehalten, wenn Vision ein Bild lang nichts findet.
    public var bridgeTime: Double = 0.15
    /// So lange (s) wird ein einzelnes verdecktes Gelenk aus dem letzten Bild ergänzt.
    public var jointHoldTime: Double = 0.25

    private struct JointState {
        var p: CGPoint
        var d: CGPoint = .zero
        var t: Double
    }
    private var joints: [Joint: JointState] = [:]
    private var last: (frame: HandFrame, t: Double, palm: CGPoint)?

    public init() {}

    public func reset() {
        joints.removeAll()
        last = nil
    }

    /// Gibt die geglättete Hand zurück (oder nil, wenn sie wirklich weg ist).
    public func update(_ frame: HandFrame?, t: Double) -> HandFrame? {
        guard let frame, let palm = Self.palm(frame) else {
            if let last, t - last.t <= bridgeTime { return last.frame }
            reset()
            return nil
        }
        // Großer Sprung (andere Hand, Fehlerkennung) → nicht hinterherziehen, neu anfangen.
        if let last, let size = frame.distance(.wrist, .middleMCP) ?? last.frame.distance(.wrist, .middleMCP) {
            let jump = hypot((palm.x - last.palm.x) * frame.aspect, palm.y - last.palm.y)
            if jump > max(size, 0.05) * 1.5 { reset() }
        }
        let shift = last.map { CGPoint(x: palm.x - $0.palm.x, y: palm.y - $0.palm.y) } ?? .zero

        var out: [Joint: CGPoint] = [:]
        for j in Joint.allCases {
            if let p = frame.points[j] {
                let c = CGFloat(frame.confidence[j] ?? 1)
                out[j] = filter(j, p, confidence: c, t: t)
            } else if var s = joints[j], t - s.t <= jointHoldTime {
                // Verdeckt: mit der Hand mitschieben, damit Pinch & Co. nicht abreißen.
                s.p = CGPoint(x: s.p.x + shift.x, y: s.p.y + shift.y)
                joints[j] = s
                out[j] = s.p
            } else {
                joints[j] = nil
            }
        }
        var smoothed = HandFrame(points: out, aspect: frame.aspect)
        smoothed.confidence = frame.confidence
        last = (smoothed, t, palm)
        return smoothed
    }

    private func filter(_ j: Joint, _ p: CGPoint, confidence: CGFloat, t: Double) -> CGPoint {
        guard var s = joints[j], t > s.t else {
            joints[j] = JointState(p: p, t: t)
            return p
        }
        let dt = t - s.t
        func alpha(_ cutoff: Double) -> CGFloat {
            let tau = 1 / (2 * Double.pi * cutoff)
            return CGFloat(1 / (1 + tau / dt))
        }
        let raw = CGPoint(x: (p.x - s.p.x) / dt, y: (p.y - s.p.y) / dt)
        let aD = alpha(1.0)
        s.d = CGPoint(x: aD * raw.x + (1 - aD) * s.d.x, y: aD * raw.y + (1 - aD) * s.d.y)
        let speed = Double(hypot(s.d.x, s.d.y))
        // Unsichere Gelenke (Konfidenz < 0.6) bekommen weniger Gewicht.
        let trust = min(max(confidence / 0.6, 0.35), 1)
        let a = alpha(minCutoff + beta * speed) * trust
        s.p = CGPoint(x: s.p.x + a * (p.x - s.p.x), y: s.p.y + a * (p.y - s.p.y))
        s.t = t
        joints[j] = s
        return s.p
    }

    static func palm(_ f: HandFrame) -> CGPoint? {
        let pts = [Joint.wrist, .indexMCP, .middleMCP, .littleMCP].compactMap { f[$0] }
        guard pts.count >= 2 else { return nil }
        return CGPoint(x: pts.map(\.x).reduce(0, +) / CGFloat(pts.count),
                       y: pts.map(\.y).reduce(0, +) / CGFloat(pts.count))
    }
}
