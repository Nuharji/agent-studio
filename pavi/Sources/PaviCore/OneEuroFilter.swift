import Foundation

/// 1€-Filter (Casiez et al. 2012): glättet stark bei langsamer Bewegung
/// (kein Zittern) und wenig bei schneller Bewegung (keine Verzögerung).
public struct OneEuroFilter: Sendable {
    public var minCutoff: Double
    public var beta: Double
    public var dCutoff: Double

    private var xPrev: Double?
    private var dxPrev: Double = 0
    private var tPrev: Double?

    public init(minCutoff: Double = 1.0, beta: Double = 0.007, dCutoff: Double = 1.0) {
        self.minCutoff = minCutoff
        self.beta = beta
        self.dCutoff = dCutoff
    }

    private static func alpha(cutoff: Double, dt: Double) -> Double {
        let tau = 1.0 / (2 * Double.pi * cutoff)
        return 1.0 / (1.0 + tau / dt)
    }

    public mutating func reset() {
        xPrev = nil
        tPrev = nil
        dxPrev = 0
    }

    public mutating func filter(_ x: Double, t: Double) -> Double {
        guard let xp = xPrev, let tp = tPrev, t > tp else {
            xPrev = x
            tPrev = t
            return x
        }
        let dt = t - tp
        let dx = (x - xp) / dt
        let aD = Self.alpha(cutoff: dCutoff, dt: dt)
        let dxHat = aD * dx + (1 - aD) * dxPrev
        let cutoff = minCutoff + beta * abs(dxHat)
        let a = Self.alpha(cutoff: cutoff, dt: dt)
        let xHat = a * x + (1 - a) * xp
        xPrev = xHat
        dxPrev = dxHat
        tPrev = t
        return xHat
    }
}

public struct OneEuroFilter2D: Sendable {
    public var x: OneEuroFilter
    public var y: OneEuroFilter

    public init(minCutoff: Double = 1.0, beta: Double = 0.007) {
        x = OneEuroFilter(minCutoff: minCutoff, beta: beta)
        y = OneEuroFilter(minCutoff: minCutoff, beta: beta)
    }

    public mutating func set(minCutoff: Double, beta: Double) {
        x.minCutoff = minCutoff; y.minCutoff = minCutoff
        x.beta = beta; y.beta = beta
    }

    public mutating func reset() { x.reset(); y.reset() }

    public mutating func filter(_ p: CGPointLike, t: Double) -> CGPointLike {
        CGPointLike(x: x.filter(p.x, t: t), y: y.filter(p.y, t: t))
    }
}

/// Kleiner Punkt-Typ ohne CoreGraphics-Abhängigkeit im Filter.
public struct CGPointLike: Sendable, Equatable {
    public var x: Double
    public var y: Double
    public init(x: Double, y: Double) { self.x = x; self.y = y }
}
