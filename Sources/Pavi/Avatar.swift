import SwiftUI

/// Pavis Gesicht: ein holografischer Kopf im HUD-Stil mit Bob-Frisur, Lidstrich und Lächeln.
/// Reagiert auf den Assistenten-Zustand:
/// - bereit: entspannter Blick, schiefes Lächeln, ab und zu ein Zwinkern
/// - zuhören: wache Augen, Schallwellen am Ohr
/// - denken: Blick nach oben, Scan-Linie
/// - sprechen: Mund bewegt sich
/// - aus: Augen zu, gedimmt
struct PaviAvatar: View {
    let state: VoiceState
    /// Feste Zeit (für Vorschaubilder); nil = live animiert.
    var fixedTime: Double? = nil

    var body: some View {
        if let fixedTime {
            Canvas { ctx, size in AvatarPainter(state: state, t: fixedTime).draw(ctx, size: size) }
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { tl in
                Canvas { ctx, size in
                    AvatarPainter(state: state, t: tl.date.timeIntervalSinceReferenceDate).draw(ctx, size: size)
                }
            }
        }
    }
}

private struct AvatarPainter {
    let state: VoiceState
    let t: Double

    private let accent = PaviTheme.accent
    private let deep = PaviTheme.accentDeep
    private let glow = Color(red: 0.55, green: 1.0, blue: 0.92)
    private let lip = Color(red: 1.0, green: 0.42, blue: 0.62)

    // MARK: Ausdruck je Zustand

    /// 0 = zu, 1 = offen
    private var eyeOpen: (left: CGFloat, right: CGFloat) {
        let blink = Self.pulse(t, period: 4.3, width: 0.16)
        var base: CGFloat
        switch state {
        case .off: return (0.05, 0.05)
        case .waiting: base = 0.78       // entspannt, leicht verträumt
        case .listening: base = 1.08
        case .thinking: base = 0.85
        case .speaking: base = 0.92
        }
        let open = base * (1 - blink)
        // Zwinkern (rechtes Auge) beim Warten
        let wink = state == .waiting ? Self.pulse(t + 2, period: 11, width: 0.45) : 0
        return (open, open * (1 - wink * 0.95))
    }

    private var winking: CGFloat { state == .waiting ? Self.pulse(t + 2, period: 11, width: 0.45) : 0 }

    /// Blickrichtung (-1…1)
    private var gaze: CGPoint {
        switch state {
        case .off: return .zero
        case .waiting: return CGPoint(x: 0.45 * sin(t * 0.37), y: 0.15 * sin(t * 0.23))
        case .listening: return CGPoint(x: 0.1 * sin(t * 1.3), y: 0)
        case .thinking:
            // Ruckartige Blicksprünge nach oben links/rechts
            let step = floor(t * 1.4)
            return CGPoint(x: sin(step * 12.9898) > 0 ? 0.7 : -0.6, y: -0.75)
        case .speaking: return CGPoint(x: 0.15 * sin(t * 0.9), y: 0.05)
        }
    }

    /// Mundöffnung 0…1
    private var mouthOpen: CGFloat {
        switch state {
        case .speaking:
            let v = abs(sin(t * 9.0) * sin(t * 2.7 + 1)) * (0.7 + 0.3 * sin(t * 1.3))
            return CGFloat(0.12 + 0.88 * v)
        case .listening: return 0.18
        default: return 0
        }
    }

    /// Glühen (pulsiert)
    private var aura: CGFloat {
        switch state {
        case .off: 0.25
        case .waiting: 0.55 + 0.1 * CGFloat(sin(t * 1.6))
        case .listening: 0.8 + 0.2 * CGFloat(sin(t * 6))
        case .thinking: 0.7 + 0.15 * CGFloat(sin(t * 3))
        case .speaking: 0.75 + 0.25 * mouthOpen
        }
    }

    /// Kurzer Ausschlag 0…1, einmal pro Periode.
    static func pulse(_ t: Double, period: Double, width: Double) -> CGFloat {
        let phase = t.truncatingRemainder(dividingBy: period)
        guard phase < width else { return 0 }
        return CGFloat(sin(phase / width * .pi))
    }

    // MARK: Zeichnen (Koordinaten 0…100)

    func draw(_ context: GraphicsContext, size: CGSize) {
        let u = min(size.width, size.height) / 100
        let ox = (size.width - 100 * u) / 2, oy = (size.height - 100 * u) / 2
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: ox + x * u, y: oy + y * u) }

        var ctx = context
        ctx.opacity = state == .off ? 0.5 : 1

        // Aura
        let auraRect = CGRect(origin: p(4, 6), size: CGSize(width: 92 * u, height: 92 * u))
        ctx.fill(Path(ellipseIn: auraRect),
                 with: .radialGradient(Gradient(colors: [accent.opacity(0.35 * aura), accent.opacity(0)]),
                                       center: p(50, 52), startRadius: 0, endRadius: 46 * u))

        // Haare hinten (Bob, links länger)
        var back = Path()
        back.move(to: p(50, 9))
        back.addCurve(to: p(84, 44), control1: p(72, 8), control2: p(86, 24))
        back.addCurve(to: p(80, 76), control1: p(83, 58), control2: p(84, 70))
        back.addCurve(to: p(70, 74), control1: p(77, 79), control2: p(72, 78))
        back.addLine(to: p(30, 80))
        back.addCurve(to: p(15, 82), control1: p(24, 84), control2: p(17, 85))
        back.addCurve(to: p(16, 40), control1: p(13, 66), control2: p(12, 52))
        back.addCurve(to: p(50, 9), control1: p(18, 22), control2: p(32, 9))
        back.closeSubpath()
        ctx.fill(back, with: .linearGradient(Gradient(colors: [deep.opacity(0.95), Color(red: 0.02, green: 0.22, blue: 0.24)]),
                                             startPoint: p(50, 10), endPoint: p(50, 85)))

        // Gesicht
        var face = Path()
        face.move(to: p(50, 20))
        face.addCurve(to: p(74, 46), control1: p(66, 20), control2: p(75, 31))
        face.addCurve(to: p(50, 88), control1: p(73, 66), control2: p(61, 87.5))
        face.addCurve(to: p(26, 46), control1: p(39, 87.5), control2: p(27, 66))
        face.addCurve(to: p(50, 20), control1: p(25, 31), control2: p(34, 20))
        face.closeSubpath()
        ctx.fill(face, with: .linearGradient(Gradient(colors: [Color(red: 0.10, green: 0.32, blue: 0.32), Color(red: 0.03, green: 0.12, blue: 0.13)]),
                                             startPoint: p(40, 22), endPoint: p(58, 90)))
        // Wangenknochen-Licht
        ctx.fill(Path(ellipseIn: CGRect(origin: p(28, 56), size: CGSize(width: 12 * u, height: 7 * u))),
                 with: .radialGradient(Gradient(colors: [lip.opacity(0.22), lip.opacity(0)]), center: p(34, 59.5), startRadius: 0, endRadius: 7 * u))
        ctx.fill(Path(ellipseIn: CGRect(origin: p(60, 56), size: CGSize(width: 12 * u, height: 7 * u))),
                 with: .radialGradient(Gradient(colors: [lip.opacity(0.22 + 0.25 * winking), lip.opacity(0)]), center: p(66, 59.5), startRadius: 0, endRadius: 7 * u))
        var glowCtx = ctx
        glowCtx.addFilter(.shadow(color: accent.opacity(0.9), radius: 3 * u))
        glowCtx.stroke(face, with: .color(accent.opacity(0.85)), lineWidth: 1.1 * u)

        // Schaltkreis-Linien auf der Wange (holografisch)
        var circuit = Path()
        circuit.move(to: p(70, 62)); circuit.addLine(to: p(64, 66)); circuit.addLine(to: p(64, 71))
        circuit.move(to: p(72, 56)); circuit.addLine(to: p(67, 59))
        ctx.stroke(circuit, with: .color(accent.opacity(0.55)), lineWidth: 0.6 * u)
        ctx.fill(Path(ellipseIn: CGRect(origin: p(63.2, 70.5), size: CGSize(width: 1.6 * u, height: 1.6 * u))), with: .color(glow))

        drawEyes(ctx, p: p, u: u)
        drawBrows(ctx, p: p, u: u)

        // Nase
        var nose = Path()
        nose.move(to: p(50.8, 61)); nose.addQuadCurve(to: p(49, 66), control: p(51.8, 64.5))
        ctx.stroke(nose, with: .color(accent.opacity(0.35)), style: StrokeStyle(lineWidth: 0.7 * u, lineCap: .round))

        drawMouth(ctx, p: p, u: u)

        // feine Rasterzeilen (Hologramm)
        var lines = ctx
        lines.clip(to: face)
        var y: CGFloat = 20
        while y < 90 {
            lines.fill(Path(CGRect(origin: p(20, y), size: CGSize(width: 60 * u, height: 0.35 * u))), with: .color(.black.opacity(0.16)))
            y += 2.2
        }

        // Pony (seitlich gescheitelt, vorne über dem Gesicht)
        var fringe = Path()
        fringe.move(to: p(23, 46))
        fringe.addCurve(to: p(48, 9), control1: p(19, 26), control2: p(30, 9))
        fringe.addCurve(to: p(82, 42), control1: p(68, 9), control2: p(82, 22))
        fringe.addCurve(to: p(77, 60), control1: p(82, 50), control2: p(80, 56))
        // Unterkante: von der rechten Schläfe schräg hoch zum Scheitel
        fringe.addCurve(to: p(42, 24), control1: p(74, 42), control2: p(60, 26))
        fringe.addCurve(to: p(29, 33), control1: p(36, 24), control2: p(31, 28))
        fringe.addCurve(to: p(23, 46), control1: p(27, 38), control2: p(25, 43))
        fringe.closeSubpath()
        ctx.fill(fringe, with: .linearGradient(Gradient(colors: [glow, accent, deep]),
                                               startPoint: p(30, 12), endPoint: p(70, 42)))
        // Glanzsträhnen
        for (a, b, c) in [(p(27, 38), p(44, 14), p(31, 20)), (p(48, 15), p(76, 48), p(70, 20)), (p(54, 22), p(74, 54), p(70, 30))] {
            var s = Path(); s.move(to: a); s.addQuadCurve(to: b, control: c)
            ctx.stroke(s, with: .color(.white.opacity(0.55)), style: StrokeStyle(lineWidth: 0.7 * u, lineCap: .round))
        }

        // Ohr-Wellen beim Zuhören
        if state == .listening {
            for k in 0..<3 {
                let f = CGFloat((t * 1.2 + Double(k) / 3).truncatingRemainder(dividingBy: 1))
                var w = Path()
                w.addArc(center: p(80, 54), radius: (5 + f * 14) * u, startAngle: .degrees(-40), endAngle: .degrees(40), clockwise: false)
                ctx.stroke(w, with: .color(accent.opacity(0.8 * (1 - f))), lineWidth: 1 * u)
            }
        }

        // Scan-Linie beim Denken
        if state == .thinking {
            let y = 20 + CGFloat((t * 0.8).truncatingRemainder(dividingBy: 1)) * 70
            var c = ctx
            c.clip(to: face)
            c.fill(Path(CGRect(origin: p(20, y - 1.5), size: CGSize(width: 60 * u, height: 3 * u))),
                   with: .linearGradient(Gradient(colors: [accent.opacity(0), glow.opacity(0.7), accent.opacity(0)]),
                                         startPoint: p(20, y), endPoint: p(80, y)))
        }

    }

    private func drawEyes(_ ctx: GraphicsContext, p: (CGFloat, CGFloat) -> CGPoint, u: CGFloat) {
        let open = eyeOpen
        for (cx, o, side) in [(CGFloat(39), open.left, CGFloat(-1)), (CGFloat(61), open.right, CGFloat(1))] {
            let cy: CGFloat = 52
            let w: CGFloat = 8
            let h = 5 * max(o, 0.02)
            // Mandelform
            var eye = Path()
            eye.move(to: p(cx - w * side, cy + 0.4))
            eye.addQuadCurve(to: p(cx + w * side, cy - 1.0), control: p(cx, cy - 2 * h))
            eye.addQuadCurve(to: p(cx - w * side, cy + 0.4), control: p(cx, cy + 1.3 * h))
            eye.closeSubpath()
            if o > 0.1 {
                ctx.fill(eye, with: .color(Color(red: 0.01, green: 0.06, blue: 0.07)))
                var iris = ctx
                iris.clip(to: eye)
                let g = gaze
                let ic = p(cx + g.x * 2.6, cy - 0.3 + g.y * 1.6)
                let r: CGFloat = 3.3 * u
                iris.fill(Path(ellipseIn: CGRect(x: ic.x - r * 1.8, y: ic.y - r * 1.8, width: r * 3.6, height: r * 3.6)),
                          with: .radialGradient(Gradient(colors: [accent.opacity(0.5), accent.opacity(0)]), center: ic, startRadius: 0, endRadius: r * 1.8))
                iris.fill(Path(ellipseIn: CGRect(x: ic.x - r, y: ic.y - r, width: 2 * r, height: 2 * r)),
                          with: .radialGradient(Gradient(colors: [.white, glow, accent, deep]), center: ic, startRadius: 0, endRadius: r))
                iris.fill(Path(ellipseIn: CGRect(x: ic.x - r * 0.35, y: ic.y - r * 0.35, width: r * 0.7, height: r * 0.7)), with: .color(.black.opacity(0.75)))
                // Lichtreflex
                iris.fill(Path(ellipseIn: CGRect(x: ic.x + r * 0.15, y: ic.y - r * 0.75, width: r * 0.55, height: r * 0.55)), with: .color(.white))
            }
            // Oberlid mit Lidstrich und Flügel
            var lid = Path()
            lid.move(to: p(cx - w * side, cy + 0.4))
            lid.addQuadCurve(to: p(cx + w * side, cy - 1.0), control: p(cx, cy - 2 * h))
            lid.addLine(to: p(cx + (w + 3.2) * side, cy - 3.4))   // Cat-Eye
            var lidCtx = ctx
            lidCtx.addFilter(.shadow(color: accent.opacity(0.8), radius: 1.5 * u))
            lidCtx.stroke(lid, with: .color(glow), style: StrokeStyle(lineWidth: 1.3 * u, lineCap: .round, lineJoin: .round))
        }
    }

    private func drawBrows(_ ctx: GraphicsContext, p: (CGFloat, CGFloat) -> CGPoint, u: CGFloat) {
        let raise: (CGFloat, CGFloat) = switch state {
        case .off: (0, 0)
        case .waiting: (0, 1.6 + 1.5 * winking)    // eine Braue keck hochgezogen
        case .listening: (2.2, 2.2)
        case .thinking: (2.5, -0.5)
        case .speaking: (1.0 + 0.8 * mouthOpen, 1.0 + 0.8 * mouthOpen)
        }
        for (cx, r, side) in [(CGFloat(39), raise.0, CGFloat(-1)), (CGFloat(61), raise.1, CGFloat(1))] {
            var b = Path()
            b.move(to: p(cx - 6 * side, 45.5 - r * 0.5))
            b.addQuadCurve(to: p(cx + 7.5 * side, 44.5 - r), control: p(cx + 1 * side, 41.5 - r * 1.2))
            ctx.stroke(b, with: .color(accent.opacity(0.9)), style: StrokeStyle(lineWidth: 1.1 * u, lineCap: .round))
        }
    }

    private func drawMouth(_ ctx: GraphicsContext, p: (CGFloat, CGFloat) -> CGPoint, u: CGFloat) {
        let cy: CGFloat = 74
        let open = mouthOpen
        // Lächeln: rechts höher (schiefes Grinsen), beim Zwinkern breiter
        let smirk: CGFloat = switch state {
        case .waiting: 1.6 + 1.2 * winking
        case .speaking: 0.8
        case .listening: 0.5
        case .thinking: -0.3
        case .off: 0.4
        }
        let shift: CGFloat = state == .thinking ? 2.0 : 0
        let left = p(43 + shift, cy - smirk * 0.4)
        let right = p(57.5 + shift, cy - smirk)
        let mid = 50 + shift

        // Oberlippe (Amorbogen)
        var upper = Path()
        upper.move(to: left)
        upper.addQuadCurve(to: p(mid - 1.3, cy - 2.0 - open * 0.6), control: p(mid - 4, cy - 2.2))
        upper.addQuadCurve(to: p(mid + 1.3, cy - 2.0 - open * 0.6), control: p(mid, cy - 0.9))
        upper.addQuadCurve(to: right, control: p(mid + 4.5, cy - 2.4))
        // Unterlippe
        let drop = 2.6 + open * 4.5
        upper.addQuadCurve(to: left, control: p(mid + 0.5, cy + drop + 1.2))
        upper.closeSubpath()
        ctx.fill(upper, with: .linearGradient(Gradient(colors: [lip.opacity(0.95), Color(red: 0.75, green: 0.18, blue: 0.42)]),
                                              startPoint: p(mid, cy - 2.5), endPoint: p(mid, cy + drop)))
        // Mundspalt bzw. geöffneter Mund
        if open > 0.08 {
            var inner = Path()
            inner.move(to: p(44.5 + shift, cy - smirk * 0.4))
            inner.addQuadCurve(to: p(56 + shift, cy - smirk * 0.9), control: p(mid, cy - 0.4))
            inner.addQuadCurve(to: p(44.5 + shift, cy - smirk * 0.4), control: p(mid, cy + open * 5.2))
            ctx.fill(inner, with: .color(Color(red: 0.12, green: 0.02, blue: 0.06)))
        } else {
            var line = Path()
            line.move(to: left)
            line.addQuadCurve(to: right, control: p(mid, cy + 0.6))
            ctx.stroke(line, with: .color(Color(red: 0.35, green: 0.05, blue: 0.16)), lineWidth: 0.6 * u)
        }
        // Glanz auf der Unterlippe
        var gloss = Path()
        gloss.move(to: p(mid - 2, cy + 1.6 + open * 3.2))
        gloss.addQuadCurve(to: p(mid + 2.5, cy + 1.4 + open * 3.2), control: p(mid, cy + 2.2 + open * 3.2))
        ctx.stroke(gloss, with: .color(.white.opacity(0.7)), style: StrokeStyle(lineWidth: 0.6 * u, lineCap: .round))
    }
}


/// Avatar in allen Zuständen als Bild (Pavi --render-avatar bild.png).
@MainActor func renderAvatarPreview(to path: String) {
        let states: [(VoiceState, Double, String)] = [(.waiting, 1, "BEREIT"), (.waiting, 9.2, "ZWINKERN"), (.listening, 1, "ZUHÖREN"),
                                                       (.thinking, 0.55, "DENKEN"), (.speaking, 0.52, "SPRECHEN"), (.off, 1, "AUS")]
        let view = HStack(spacing: 18) {
            ForEach(Array(states.enumerated()), id: \.offset) { _, s in
                VStack {
                    PaviAvatar(state: s.0, fixedTime: s.1).frame(width: 220, height: 220)
                    Text(s.2).font(PaviTheme.mono(14, .bold)).foregroundStyle(PaviTheme.accent)
                }
            }
        }
        .padding(24)
        .background(PaviTheme.panel)
        let r = ImageRenderer(content: view)
        r.scale = 2
        if let img = r.nsImage, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: path))
        }
}
