import SwiftUI

/// Pavis Gesicht: ein Anime-Katzenmädchen mit hellblauen Haaren, Katzenohren und Glöckchen-Halsband.
/// Reagiert auf den Assistenten-Zustand:
/// - bereit: Katzenmund mit Eckzahn, Blick wandert, ab und zu ein Zwinkern
/// - zuhören: Ohren gespitzt, große Augen
/// - denken: Blick nach oben, Ohren schräg, Gedankenpunkte
/// - sprechen: Mund bewegt sich
/// - aus: schläft (Augen zu, „z“)
/// Blinzeln, Ohrenzucken und leichtes Atmen laufen immer.
struct PaviAvatar: View {
    let state: VoiceState
    /// Feste Zeit (für Vorschaubilder); nil = live animiert.
    var fixedTime: Double? = nil

    var body: some View {
        if AvatarImages.available {
            ImageAvatar(state: state, fixedTime: fixedTime)
        } else if let fixedTime {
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

/// Bilder des Avatars (mit Draw Things erzeugt): normal, sprechend, Augen zu.
enum AvatarImages {
    static let idle = load("avatar-idle")
    static let talk = load("avatar-talk")
    static let blink = load("avatar-blink")
    static var available: Bool { idle != nil }

    private static func load(_ name: String) -> NSImage? {
        Bundle.main.url(forResource: name, withExtension: "png").flatMap(NSImage.init(contentsOf:))
    }
}

/// Bild-Avatar: wechselt zwischen den Bildern (Blinzeln, Mund) und legt Effekte je Zustand darüber.
private struct ImageAvatar: View {
    let state: VoiceState
    let fixedTime: Double?

    var body: some View {
        if let fixedTime {
            frame(t: fixedTime)
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { tl in
                frame(t: tl.date.timeIntervalSinceReferenceDate)
            }
        }
    }

    private func image(t: Double) -> NSImage? {
        let blink = AvatarPainter.pulse(t, period: 4.3, width: 0.18) > 0.3
        switch state {
        case .off: return AvatarImages.blink ?? AvatarImages.idle
        case .speaking:
            let v = abs(sin(t * 9.0) * sin(t * 2.7 + 1))
            if blink, let b = AvatarImages.blink { return b }
            return v > 0.35 ? (AvatarImages.talk ?? AvatarImages.idle) : AvatarImages.idle
        default:
            return blink ? (AvatarImages.blink ?? AvatarImages.idle) : AvatarImages.idle
        }
    }

    @ViewBuilder private func frame(t: Double) -> some View {
        let breath = 1 + 0.012 * sin(t * 1.6)
        let tilt: Double = switch state {
        case .thinking: 4 * sin(t * 1.3)
        case .waiting: 1.5 * sin(t * 0.5)
        default: 0
        }
        let ring: Double = switch state {
        case .off: 0.25
        case .listening: 0.75 + 0.25 * sin(t * 6)
        case .speaking: 0.8
        default: 0.55
        }
        GeometryReader { geo in
            let d = min(geo.size.width, geo.size.height)
            ZStack {
                if let img = image(t: t) {
                    Image(nsImage: img)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFill()
                        .frame(width: d, height: d)
                        .scaleEffect(breath)
                        .rotationEffect(.degrees(tilt))
                        .clipShape(RoundedRectangle(cornerRadius: d * 0.22, style: .continuous))
                        .saturation(state == .off ? 0.35 : 1)
                        .opacity(state == .off ? 0.7 : 1)
                }
                RoundedRectangle(cornerRadius: d * 0.22, style: .continuous)
                    .stroke(PaviTheme.accent.opacity(ring), lineWidth: max(1.5, d * 0.03))
                    .shadow(color: PaviTheme.accent.opacity(ring * 0.8), radius: d * 0.08)
                if state == .listening {
                    // Wellen breiten sich vom Rand aus
                    ForEach(0..<2, id: \.self) { k in
                        let f = (t * 1.1 + Double(k) * 0.5).truncatingRemainder(dividingBy: 1)
                        RoundedRectangle(cornerRadius: d * 0.22 * (1 + 0.35 * f), style: .continuous)
                            .stroke(PaviTheme.accent.opacity(0.7 * (1 - f)), lineWidth: 1)
                            .frame(width: d * (1 + 0.35 * f), height: d * (1 + 0.35 * f))
                    }
                }
                if state == .thinking {
                    HStack(spacing: d * 0.04) {
                        ForEach(0..<3, id: \.self) { k in
                            Circle().fill(.white.opacity(Int(t * 3) % 4 > k ? 0.95 : 0.3))
                                .frame(width: d * 0.08, height: d * 0.08)
                        }
                    }
                    .padding(d * 0.04)
                    .background(Capsule().fill(Color.black.opacity(0.55)))
                    .offset(x: d * 0.36, y: -d * 0.42)
                }
                if state == .off {
                    Text("z z").font(.system(size: d * 0.2, weight: .bold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.85))
                        .offset(x: d * 0.4, y: -d * 0.4 - CGFloat(sin(t * 1.5)) * d * 0.03)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }
}

private struct AvatarPainter {
    let state: VoiceState
    let t: Double

    // Farben
    private let skin = Color(red: 1.0, green: 0.90, blue: 0.85)
    private let skinShade = Color(red: 0.97, green: 0.78, blue: 0.75)
    private let hairLight = Color(red: 0.74, green: 0.93, blue: 1.0)
    private let hair = Color(red: 0.45, green: 0.77, blue: 0.99)
    private let hairDark = Color(red: 0.26, green: 0.52, blue: 0.88)
    private let line = Color(red: 0.22, green: 0.20, blue: 0.36)
    private let irisTop = Color(red: 0.16, green: 0.30, blue: 0.82)
    private let irisBottom = Color(red: 0.50, green: 0.84, blue: 1.0)
    private let blush = Color(red: 1.0, green: 0.50, blue: 0.58)
    private let earInner = Color(red: 1.0, green: 0.84, blue: 0.88)
    private let mouthInner = Color(red: 0.62, green: 0.16, blue: 0.28)
    private let tongue = Color(red: 1.0, green: 0.52, blue: 0.60)

    // MARK: Ausdruck

    static func pulse(_ t: Double, period: Double, width: Double) -> CGFloat {
        let phase = t.truncatingRemainder(dividingBy: period)
        guard phase < width else { return 0 }
        return CGFloat(sin(phase / width * .pi))
    }

    private var winking: CGFloat { state == .waiting ? Self.pulse(t + 2, period: 11, width: 0.5) : 0 }

    /// 0 = zu, 1 = offen (je Auge)
    private var eyeOpen: (CGFloat, CGFloat) {
        if state == .off { return (0, 0) }
        let blink = Self.pulse(t, period: 4.3, width: 0.17)
        let base: CGFloat = state == .listening ? 1.08 : (state == .thinking ? 0.9 : 1)
        let o = base * (1 - blink)
        return (o, o * (1 - winking))
    }

    private var gaze: CGPoint {
        switch state {
        case .off: return .zero
        case .waiting: return CGPoint(x: 0.5 * sin(t * 0.37), y: 0.15 * sin(t * 0.23))
        case .listening: return CGPoint(x: 0.1 * sin(t * 1.1), y: 0)
        case .thinking:
            let step = floor(t * 1.2)
            return CGPoint(x: sin(step * 12.9898) > 0 ? 0.6 : -0.5, y: -0.8)
        case .speaking: return CGPoint(x: 0.15 * sin(t * 0.9), y: 0.05)
        }
    }

    private var mouthOpen: CGFloat {
        guard state == .speaking else { return 0 }
        let v = abs(sin(t * 9.0) * sin(t * 2.7 + 1)) * (0.7 + 0.3 * sin(t * 1.3))
        return CGFloat(0.15 + 0.85 * v)
    }

    /// Ohrenwinkel (Grad, nach außen positiv) und Größe
    private var ear: (angle: Double, scale: CGFloat) {
        let twitch = Double(Self.pulse(t + 0.7, period: 5.7, width: 0.25)) * 9
        switch state {
        case .off: return (14, 0.92)                         // hängen etwas
        case .listening: return (-4 + 3 * sin(t * 5), 1.1)   // gespitzt
        case .thinking: return (8 + twitch, 1)
        default: return (twitch, 1)
        }
    }

    // MARK: Zeichnen (Koordinaten 0…100)

    func draw(_ context: GraphicsContext, size: CGSize) {
        let u = min(size.width, size.height) / 100
        var ctx = context
        ctx.translateBy(x: (size.width - 100 * u) / 2, y: (size.height - 100 * u) / 2)
        ctx.scaleBy(x: u, y: u)

        // weicher Schein hinter dem Kopf
        ctx.fill(Path(ellipseIn: CGRect(x: 6, y: 4, width: 88, height: 88)),
                 with: .radialGradient(Gradient(colors: [hair.opacity(0.35), hair.opacity(0)]),
                                       center: CGPoint(x: 50, y: 46), startRadius: 0, endRadius: 44))

        let breath = CGFloat(sin(t * 1.6)) * 0.6
        ctx.translateBy(x: 0, y: breath)
        let sway = CGFloat(sin(t * 1.1)) * 1.2

        drawBackHair(ctx, sway: sway)
        drawBody(ctx)
        drawEars(ctx)
        drawFace(ctx)
        drawEyes(ctx)
        drawMouth(ctx)
        drawBangs(ctx, sway: sway)
        drawExtras(ctx)
    }

    private func drawBackHair(_ ctx: GraphicsContext, sway: CGFloat) {
        var p = Path()
        p.move(to: CGPoint(x: 50, y: 10))
        p.addCurve(to: CGPoint(x: 84, y: 44), control1: CGPoint(x: 72, y: 10), control2: CGPoint(x: 84, y: 26))
        p.addCurve(to: CGPoint(x: 88 + sway, y: 96), control1: CGPoint(x: 85, y: 64), control2: CGPoint(x: 90 + sway, y: 82))
        p.addLine(to: CGPoint(x: 12 + sway, y: 96))
        p.addCurve(to: CGPoint(x: 16, y: 44), control1: CGPoint(x: 10 + sway, y: 82), control2: CGPoint(x: 15, y: 64))
        p.addCurve(to: CGPoint(x: 50, y: 10), control1: CGPoint(x: 16, y: 26), control2: CGPoint(x: 28, y: 10))
        p.closeSubpath()
        ctx.fill(p, with: .linearGradient(Gradient(colors: [hair, hairDark]), startPoint: CGPoint(x: 50, y: 20), endPoint: CGPoint(x: 50, y: 96)))
    }

    private func drawBody(_ ctx: GraphicsContext) {
        // Hals
        ctx.fill(Path(CGRect(x: 43.5, y: 68, width: 13, height: 22)), with: .color(skinShade))
        // Oberteil (hochgeschlossen, schlicht)
        var top = Path()
        top.move(to: CGPoint(x: 14, y: 100))
        top.addCurve(to: CGPoint(x: 38, y: 86), control1: CGPoint(x: 16, y: 92), control2: CGPoint(x: 26, y: 87))
        top.addQuadCurve(to: CGPoint(x: 62, y: 86), control: CGPoint(x: 50, y: 92))
        top.addCurve(to: CGPoint(x: 86, y: 100), control1: CGPoint(x: 74, y: 87), control2: CGPoint(x: 84, y: 92))
        top.closeSubpath()
        ctx.fill(top, with: .linearGradient(Gradient(colors: [Color(red: 0.20, green: 0.22, blue: 0.34), Color(red: 0.10, green: 0.11, blue: 0.18)]),
                                            startPoint: CGPoint(x: 50, y: 86), endPoint: CGPoint(x: 50, y: 100)))
        var trim = Path()
        trim.move(to: CGPoint(x: 38, y: 86)); trim.addQuadCurve(to: CGPoint(x: 62, y: 86), control: CGPoint(x: 50, y: 92))
        ctx.stroke(trim, with: .color(irisBottom.opacity(0.8)), lineWidth: 0.9)
        // Halsband mit Glöckchen
        ctx.fill(Path(roundedRect: CGRect(x: 42.5, y: 76, width: 15, height: 3.2), cornerRadius: 1.2), with: .color(Color(red: 0.12, green: 0.10, blue: 0.16)))
        let swing = CGFloat(sin(t * 2.2)) * 0.5
        let bell = CGRect(x: 47.8 + swing, y: 78.4, width: 4.4, height: 4.4)
        ctx.fill(Path(ellipseIn: bell), with: .radialGradient(Gradient(colors: [Color(red: 1, green: 0.95, blue: 0.6), Color(red: 0.95, green: 0.72, blue: 0.2)]),
                                                              center: CGPoint(x: bell.midX - 0.6, y: bell.midY - 0.8), startRadius: 0, endRadius: 2.8))
        var slit = Path(); slit.move(to: CGPoint(x: bell.midX - 1.2, y: bell.midY + 0.7)); slit.addLine(to: CGPoint(x: bell.midX + 1.2, y: bell.midY + 0.7))
        ctx.stroke(slit, with: .color(Color(red: 0.55, green: 0.38, blue: 0.1)), lineWidth: 0.5)
    }

    private func drawEars(_ ctx: GraphicsContext) {
        let (angle, scale) = ear
        for side in [CGFloat(-1), 1] {
            let pivot = CGPoint(x: 50 + 20 * side, y: 22)
            let rot = CGAffineTransform(translationX: pivot.x, y: pivot.y)
                .rotated(by: CGFloat(angle) * side * .pi / 180)
                .scaledBy(x: scale, y: scale)
            func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * side, y: y).applying(rot) }
            var outer = Path()
            outer.move(to: pt(-10, 5))
            outer.addQuadCurve(to: pt(4, -21), control: pt(-6, -12))
            outer.addQuadCurve(to: pt(11, 4), control: pt(12, -10))
            outer.closeSubpath()
            ctx.fill(outer, with: .linearGradient(Gradient(colors: [hairLight, hair]), startPoint: pt(4, -20), endPoint: pt(0, 4)))
            ctx.stroke(outer, with: .color(line.opacity(0.35)), lineWidth: 0.6)
            var inner = Path()
            inner.move(to: pt(-5, 3))
            inner.addQuadCurve(to: pt(3.5, -15), control: pt(-3, -8))
            inner.addQuadCurve(to: pt(7, 3), control: pt(8, -6))
            inner.closeSubpath()
            ctx.fill(inner, with: .linearGradient(Gradient(colors: [earInner, Color.white]), startPoint: pt(3, -14), endPoint: pt(1, 3)))
            // Fell-Büschel
            for k in 0..<3 {
                var tuft = Path()
                tuft.move(to: pt(-2 + CGFloat(k) * 2.8, 3))
                tuft.addLine(to: pt(-0.5 + CGFloat(k) * 2.2, -4 - CGFloat(k % 2) * 2))
                ctx.stroke(tuft, with: .color(.white), style: StrokeStyle(lineWidth: 0.8, lineCap: .round))
            }
        }
    }

    private var facePath: Path {
        var f = Path()
        f.move(to: CGPoint(x: 28, y: 38))
        f.addCurve(to: CGPoint(x: 50, y: 72), control1: CGPoint(x: 28, y: 56), control2: CGPoint(x: 39, y: 70))
        f.addCurve(to: CGPoint(x: 72, y: 38), control1: CGPoint(x: 61, y: 70), control2: CGPoint(x: 72, y: 56))
        f.addCurve(to: CGPoint(x: 28, y: 38), control1: CGPoint(x: 72, y: 18), control2: CGPoint(x: 28, y: 18))
        f.closeSubpath()
        return f
    }

    private func drawFace(_ ctx: GraphicsContext) {
        ctx.fill(facePath, with: .linearGradient(Gradient(colors: [skinShade, skin, skin]),
                                                 startPoint: CGPoint(x: 50, y: 30), endPoint: CGPoint(x: 50, y: 72)))
        ctx.stroke(facePath, with: .color(line.opacity(0.35)), lineWidth: 0.6)
        // Wangenröte
        let extra = state == .listening ? 0.1 : winking * 0.2
        for cx in [CGFloat(35.5), 64.5] {
            ctx.fill(Path(ellipseIn: CGRect(x: cx - 5, y: 56, width: 10, height: 5)),
                     with: .radialGradient(Gradient(colors: [blush.opacity(0.55 + extra), blush.opacity(0)]),
                                           center: CGPoint(x: cx, y: 58.5), startRadius: 0, endRadius: 5))
            for k in 0..<3 {
                var l = Path()
                let x = cx - 2.6 + CGFloat(k) * 2
                l.move(to: CGPoint(x: x + 0.8, y: 57)); l.addLine(to: CGPoint(x: x - 0.2, y: 59.4))
                ctx.stroke(l, with: .color(blush.opacity(0.7)), style: StrokeStyle(lineWidth: 0.45, lineCap: .round))
            }
        }
        // Nase
        ctx.fill(Path(ellipseIn: CGRect(x: 49.6, y: 58.6, width: 0.9, height: 0.7)), with: .color(skinShade.opacity(0.9)))
    }

    private func drawEyes(_ ctx: GraphicsContext) {
        let open = eyeOpen
        for (cx, o, side) in [(CGFloat(39.5), open.0, CGFloat(-1)), (CGFloat(60.5), open.1, CGFloat(1))] {
            let cy: CGFloat = 50
            // Augenbraue (dünn, haarfarben)
            let browUp: CGFloat = state == .listening ? 1.6 : (state == .thinking ? (side < 0 ? 1.5 : -0.3) : 0)
            var brow = Path()
            brow.move(to: CGPoint(x: cx - 4.5 * side, y: 41.5 - browUp))
            brow.addQuadCurve(to: CGPoint(x: cx + 4.8 * side, y: 41 - browUp), control: CGPoint(x: cx, y: 39.5 - browUp))
            ctx.stroke(brow, with: .color(hairDark), style: StrokeStyle(lineWidth: 0.8, lineCap: .round))

            if o < 0.15 {
                // geschlossen: Bogen nach unten (schläft/blinzelt) bzw. „^“ beim Zwinkern
                var c = Path()
                if winking > 0.5 && side > 0 {
                    c.move(to: CGPoint(x: cx - 4.5, y: cy + 1.5)); c.addQuadCurve(to: CGPoint(x: cx + 4.5, y: cy + 1.5), control: CGPoint(x: cx, y: cy - 4))
                } else {
                    c.move(to: CGPoint(x: cx - 4.5, y: cy)); c.addQuadCurve(to: CGPoint(x: cx + 4.5, y: cy), control: CGPoint(x: cx, y: cy + 3.5))
                }
                ctx.stroke(c, with: .color(line), style: StrokeStyle(lineWidth: 1.3, lineCap: .round))
                continue
            }
            let w: CGFloat = 4.8, h: CGFloat = 5.8 * o
            let eyeRect = CGRect(x: cx - w, y: cy - h, width: 2 * w, height: 2 * h)
            let eye = Path(roundedRect: eyeRect, cornerSize: CGSize(width: w * 0.9, height: h * 0.9))
            ctx.fill(eye, with: .color(.white))
            var inner = ctx
            inner.clip(to: eye)
            let g = gaze
            let ic = CGPoint(x: cx + g.x * 1.4, y: cy + 0.6 + g.y * 1.3)
            let iris = CGRect(x: ic.x - 4, y: ic.y - 5, width: 8, height: 10)
            inner.fill(Path(ellipseIn: iris), with: .linearGradient(Gradient(colors: [irisTop, irisBottom]),
                                                                     startPoint: CGPoint(x: ic.x, y: iris.minY), endPoint: CGPoint(x: ic.x, y: iris.maxY)))
            inner.fill(Path(ellipseIn: CGRect(x: ic.x - 2, y: ic.y - 2.6, width: 4, height: 5.2)), with: .color(Color(red: 0.08, green: 0.10, blue: 0.32)))
            // Glanzlichter
            inner.fill(Path(ellipseIn: CGRect(x: ic.x - 3.2, y: ic.y - 4.2, width: 3.6, height: 3.6)), with: .color(.white))
            inner.fill(Path(ellipseIn: CGRect(x: ic.x + 1.2, y: ic.y + 1.6, width: 1.6, height: 1.6)), with: .color(.white.opacity(0.9)))
            // Oberes Lid (dicker Wimpernstrich mit kleinem Schwung außen)
            var lid = Path()
            lid.move(to: CGPoint(x: cx - (w + 0.6) * side, y: cy - h * 0.35))
            lid.addQuadCurve(to: CGPoint(x: cx + (w + 0.4) * side, y: cy - h * 0.55), control: CGPoint(x: cx, y: cy - h - 1.6))
            lid.addLine(to: CGPoint(x: cx + (w + 2.2) * side, y: cy - h * 0.75 - 0.8))
            ctx.stroke(lid, with: .color(line), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
            // unteres Lid (fein)
            var low = Path()
            low.move(to: CGPoint(x: cx - 2.5 * side, y: cy + h + 0.2)); low.addLine(to: CGPoint(x: cx + 2.8 * side, y: cy + h - 0.3))
            ctx.stroke(low, with: .color(line.opacity(0.5)), style: StrokeStyle(lineWidth: 0.5, lineCap: .round))
        }
    }

    private func drawMouth(_ ctx: GraphicsContext) {
        let c = CGPoint(x: 50, y: 64)
        let fang = { (x: CGFloat, y: CGFloat) -> Path in
            var f = Path(); f.move(to: CGPoint(x: x - 0.9, y: y)); f.addLine(to: CGPoint(x: x + 0.9, y: y)); f.addLine(to: CGPoint(x: x, y: y + 1.6)); f.closeSubpath(); return f
        }
        switch state {
        case .speaking:
            let h = 1.2 + mouthOpen * 4.2
            var m = Path()
            m.move(to: CGPoint(x: c.x - 3.6, y: c.y - 0.6))
            m.addQuadCurve(to: CGPoint(x: c.x + 3.6, y: c.y - 0.6), control: CGPoint(x: c.x, y: c.y))
            m.addQuadCurve(to: CGPoint(x: c.x - 3.6, y: c.y - 0.6), control: CGPoint(x: c.x, y: c.y + h * 1.6))
            m.closeSubpath()
            ctx.fill(m, with: .color(mouthInner))
            var tg = ctx; tg.clip(to: m)
            tg.fill(Path(ellipseIn: CGRect(x: c.x - 2.6, y: c.y + h * 0.7, width: 5.2, height: 4)), with: .color(tongue))
            ctx.stroke(m, with: .color(line), style: StrokeStyle(lineWidth: 0.7, lineJoin: .round))
            ctx.fill(fang(c.x - 1.9, c.y - 0.4), with: .color(.white))
        case .listening:
            ctx.fill(Path(ellipseIn: CGRect(x: c.x - 1.4, y: c.y - 1, width: 2.8, height: 2.6)), with: .color(mouthInner))
            ctx.stroke(Path(ellipseIn: CGRect(x: c.x - 1.4, y: c.y - 1, width: 2.8, height: 2.6)), with: .color(line), lineWidth: 0.6)
        case .thinking:
            var m = Path()
            m.move(to: CGPoint(x: c.x - 2.4, y: c.y)); m.addQuadCurve(to: CGPoint(x: c.x, y: c.y), control: CGPoint(x: c.x - 1.2, y: c.y - 1))
            m.addQuadCurve(to: CGPoint(x: c.x + 2.6, y: c.y - 0.4), control: CGPoint(x: c.x + 1.3, y: c.y + 1))
            ctx.stroke(m, with: .color(line), style: StrokeStyle(lineWidth: 0.8, lineCap: .round))
        default:
            // Katzenmund „ω“ mit Eckzahn
            let open = state == .waiting ? 1 + winking * 0.4 : 0.7
            var m = Path()
            m.move(to: CGPoint(x: c.x - 3.6 * open, y: c.y - 1))
            m.addQuadCurve(to: CGPoint(x: c.x, y: c.y - 0.6), control: CGPoint(x: c.x - 1.8 * open, y: c.y + 1.8))
            m.addQuadCurve(to: CGPoint(x: c.x + 3.6 * open, y: c.y - 1), control: CGPoint(x: c.x + 1.8 * open, y: c.y + 1.8))
            ctx.stroke(m, with: .color(line), style: StrokeStyle(lineWidth: 0.8, lineCap: .round, lineJoin: .round))
            if state == .waiting { ctx.fill(fang(c.x - 1.6, c.y + 0.25), with: .color(.white)) }
        }
    }

    private func drawBangs(_ ctx: GraphicsContext, sway: CGFloat) {
        // Seitensträhnen neben dem Gesicht
        for side in [CGFloat(-1), 1] {
            var lock = Path()
            let x0 = 50 + 22 * side
            lock.move(to: CGPoint(x: x0 - 2 * side, y: 30))
            lock.addCurve(to: CGPoint(x: x0 + 1 * side + sway * 0.6, y: 76), control1: CGPoint(x: x0 + 4 * side, y: 46), control2: CGPoint(x: x0 + 3 * side, y: 64))
            lock.addCurve(to: CGPoint(x: x0 - 4 * side, y: 40), control1: CGPoint(x: x0 - 2 * side, y: 64), control2: CGPoint(x: x0 - 3 * side, y: 50))
            lock.closeSubpath()
            ctx.fill(lock, with: .linearGradient(Gradient(colors: [hair, hairDark]), startPoint: CGPoint(x: x0, y: 30), endPoint: CGPoint(x: x0, y: 76)))
        }
        // Pony mit Zacken
        var b = Path()
        b.move(to: CGPoint(x: 25, y: 44))
        b.addCurve(to: CGPoint(x: 50, y: 13), control1: CGPoint(x: 22, y: 24), control2: CGPoint(x: 34, y: 13))
        b.addCurve(to: CGPoint(x: 75, y: 44), control1: CGPoint(x: 66, y: 13), control2: CGPoint(x: 78, y: 24))
        let tips: [(CGFloat, CGFloat)] = [(70, 33), (66, 42), (61, 31), (56, 41), (51, 30), (45, 40), (40, 31), (34, 42), (30, 33)]
        var prev = CGPoint(x: 75, y: 44)
        for (i, (x, y)) in tips.enumerated() {
            let pt = CGPoint(x: x, y: y)
            let ctrl = CGPoint(x: (prev.x + pt.x) / 2 + (i % 2 == 0 ? 1.5 : -0.5), y: (prev.y + pt.y) / 2 - 1)
            b.addQuadCurve(to: pt, control: ctrl)
            prev = pt
        }
        b.addQuadCurve(to: CGPoint(x: 25, y: 44), control: CGPoint(x: 26, y: 38))
        b.closeSubpath()
        ctx.fill(b, with: .linearGradient(Gradient(colors: [hairLight, hair]), startPoint: CGPoint(x: 50, y: 14), endPoint: CGPoint(x: 50, y: 42)))
        ctx.stroke(b, with: .color(hairDark.opacity(0.5)), lineWidth: 0.5)
        // Glanzring
        var ring = Path()
        ring.move(to: CGPoint(x: 33, y: 24)); ring.addQuadCurve(to: CGPoint(x: 67, y: 24), control: CGPoint(x: 50, y: 17))
        ctx.stroke(ring, with: .color(.white.opacity(0.75)), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, dash: [5, 2.5]))
        // Haarspange (kleines Dreieck) rechts
        var clip = Path()
        clip.move(to: CGPoint(x: 64, y: 27)); clip.addLine(to: CGPoint(x: 70, y: 25)); clip.addLine(to: CGPoint(x: 68, y: 31)); clip.closeSubpath()
        ctx.fill(clip, with: .color(Color(red: 0.16, green: 0.16, blue: 0.24)))
        ctx.fill(Path(ellipseIn: CGRect(x: 66.6, y: 26.8, width: 1.4, height: 1.4)), with: .color(irisBottom))
    }

    private func drawExtras(_ ctx: GraphicsContext) {
        switch state {
        case .thinking:
            // Gedankenpunkte
            for k in 0..<3 {
                let on = Int(t * 3) % 4 > k
                ctx.fill(Path(ellipseIn: CGRect(x: 80 + CGFloat(k) * 4.5, y: 14 - CGFloat(k) * 3, width: 3, height: 3)),
                         with: .color(.white.opacity(on ? 0.95 : 0.3)))
            }
        case .off:
            for k in 0..<2 {
                let f = CGFloat((t * 0.4 + Double(k) * 0.5).truncatingRemainder(dividingBy: 1))
                var z = ctx
                z.opacity = Double(1 - f)
                z.draw(Text("z").font(.system(size: 9 + CGFloat(k) * 3, weight: .bold, design: .rounded)).foregroundStyle(hairLight),
                       at: CGPoint(x: 80 + f * 6, y: 22 - f * 14 - CGFloat(k) * 4))
            }
        case .listening:
            // kleine Notenwellen am Ohr
            for k in 0..<2 {
                let f = CGFloat((t * 1.2 + Double(k) * 0.5).truncatingRemainder(dividingBy: 1))
                var w = Path()
                w.addArc(center: CGPoint(x: 78, y: 18), radius: 4 + f * 10, startAngle: .degrees(-60), endAngle: .degrees(10), clockwise: false)
                ctx.stroke(w, with: .color(.white.opacity(0.8 * Double(1 - f))), lineWidth: 1)
            }
        default: break
        }
    }
}

/// Avatar in allen Zuständen als Bild (Pavi --render-avatar bild.png).
@MainActor func renderAvatarPreview(to path: String) {
        let states: [(VoiceState, Double, String)] = [(.waiting, 1, "BEREIT"), (.waiting, 4.39, "BLINZELN"), (.listening, 1, "ZUHÖREN"),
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
