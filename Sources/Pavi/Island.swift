import AppKit
import Combine
import PaviCore
import SwiftUI

// MARK: - Geometrie

/// Der Notch, aus dem die Island wächst. Hat der Bildschirm keinen (ältere MacBooks, externe Monitore),
/// zeichnet Pavi einen künstlichen Notch oben in die Mitte der Menüleiste – die Island lebt dann komplett darin.
struct IslandGeometry: Equatable {
    /// true = künstlicher Notch (muss gezeichnet werden, auch wenn die Island ruht).
    var artificial: Bool = false
    var notchWidth: CGFloat
    var notchHeight: CGFloat

    static let artificialWidth: CGFloat = 180
    static let fallback = IslandGeometry(artificial: true, notchWidth: artificialWidth, notchHeight: 24)

    static func of(_ screen: NSScreen) -> IslandGeometry {
        let top = screen.safeAreaInsets.top
        if top > 0, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            return IslandGeometry(notchWidth: screen.frame.width - left.width - right.width + 4, notchHeight: top)
        }
        // Künstlicher Notch so hoch wie die Menüleiste (bei ausgeblendeter Menüleiste die übliche Höhe).
        let menuBar = screen.frame.maxY - screen.visibleFrame.maxY
        return IslandGeometry(artificial: true, notchWidth: artificialWidth,
                              notchHeight: menuBar > 10 ? menuBar : max(NSStatusBar.system.thickness, 24))
    }

    /// Bildschirm mit Notch, sonst der Bildschirm mit der Menüleiste.
    static var screen: NSScreen? { NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.screens.first }
}

/// Kurzer Hinweis, der kurz aus der Island herausfährt (z. B. „Blender-Plugin aktiv“).
struct IslandToast: Equatable {
    var symbol: String
    var text: String
    var id = UUID()
}

final class IslandModel: ObservableObject {
    @Published var geometry = IslandGeometry.fallback
    @Published private(set) var toast: IslandToast?
    /// Wann zuletzt eine Hand zu sehen war (nicht veröffentlicht – ändert sich mit jedem Kamerabild).
    var handSeenAt = Date.distantPast
    private var hideWork: DispatchWorkItem?

    func show(_ symbol: String, _ text: String, seconds: Double = 2.6) {
        toast = IslandToast(symbol: symbol, text: text)
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.toast = nil }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }
}

// MARK: - Fenster

/// Randloses Fenster oben in der Mitte, über der Menüleiste. Klicks gehen immer hindurch.
final class IslandPanel: NSPanel {
    static let size = NSSize(width: 440, height: 340)
    let model: IslandModel

    init<Content: View>(rootView: Content, model: IslandModel) {
        self.model = model
        super.init(contentRect: NSRect(origin: .zero, size: Self.size),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let host = NSHostingView(rootView: rootView)
        host.frame = contentRect(forFrameRect: frame)
        contentView = host
        reposition()
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    /// Nicht unter die Menüleiste schieben lassen – die Island gehört an den oberen Rand.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    func reposition() {
        guard let screen = IslandGeometry.screen else { return }
        let g = IslandGeometry.of(screen)
        if model.geometry != g { model.geometry = g }
        // Immer ganz oben am Bildschirmrand – über der Menüleiste, im (echten oder künstlichen) Notch.
        setFrame(NSRect(x: screen.frame.midX - Self.size.width / 2, y: screen.frame.maxY - Self.size.height,
                        width: Self.size.width, height: Self.size.height), display: true)
    }
}

// MARK: - Ansicht

struct IslandView: View {
    @ObservedObject var gestures: GestureController
    @ObservedObject var voice: VoiceAssistant
    @ObservedObject var settings: AppSettings
    @ObservedObject var timers: TimerCenter
    @ObservedObject var plugins: PluginManager
    @ObservedObject var model: IslandModel

    var body: some View {
        let snap = HUDSnapshot.live(gestures: gestures, voice: voice, settings: settings, timers: timers, plugins: plugins)
        // Hand kurz weg (Erkennung setzt aus) → Kamerabild nicht sofort zuklappen.
        if snap.handVisible || snap.twoHandLabel != nil { model.handSeenAt = Date() }
        return IslandBody(snap: snap, geometry: model.geometry, toast: model.toast,
                          handRecent: Date().timeIntervalSince(model.handSeenAt) < 1.2) {
            CameraPreview(session: gestures.tracker.session, mirrored: settings.mirrorPreview)
        }
    }
}

/// Die Island selbst – schwarz wie der Notch, wächst je nach Zustand. Hier lebt alles, was Pavi anzeigt.
struct IslandBody<Camera: View>: View {
    let snap: HUDSnapshot
    let geometry: IslandGeometry
    let toast: IslandToast?
    /// Hand gerade (oder vor Kurzem) im Bild.
    var handRecent: Bool = false
    @ViewBuilder let camera: () -> Camera

    enum Mode: Equatable { case hidden, compact, toast, alert, camera, voice }

    /// Wichtigstes zuerst: Sprache > Hinweis > Kamerabild > Warnung > kleine Flügel > Ruhe.
    var mode: Mode {
        switch snap.voiceState {
        case .listening, .thinking, .speaking: return .voice
        default: break
        }
        if toast != nil { return .toast }
        if snap.gesturesRunning && snap.showCamera && handRecent { return .camera }
        if !snap.errors.isEmpty { return .alert }
        if !snap.timers.isEmpty || (snap.gesturesRunning && handRecent) { return .compact }
        return .hidden
    }

    private let ear: CGFloat = 9
    private let restWing: CGFloat = 30
    private var topRow: CGFloat { geometry.notchHeight }

    private var width: CGFloat {
        switch mode {
        // Echter Notch: „Ohren“ liegen im Notch → unsichtbar. Künstlicher: Ohren sichtbar, wie aus dem Rand gewachsen.
        // Ruhe: Echter Notch bekommt kleine Flügel (Pavi-Kugel links, Pegel rechts); der künstliche trägt Pavi in sich.
        case .hidden: return geometry.artificial ? geometry.notchWidth + 2 * ear : geometry.notchWidth + 2 * restWing + 2 * ear
        case .compact: return max(geometry.notchWidth, 60) + 2 * 92 + 2 * ear
        case .toast: return max(geometry.notchWidth + 2 * 100, 340) + 2 * ear
        case .alert: return 380
        case .camera: return 300
        case .voice: return 400
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            content
                .frame(width: width, alignment: .top)
                .background(background)
                .clipShape(shape)
                // Leuchtender blauer Rand mit umlaufendem Lichtpunkt – oben unsichtbar, damit die Island nahtlos in den Notch übergeht.
                .overlay(PaviRim(shape: shape, intensity: mode == .hidden ? 0.45 : 1, speed: rimSpeed))
                .shadow(color: PaviTheme.accent.opacity(glow), radius: 18, y: 4)
                .shadow(color: .black.opacity(mode == .hidden ? 0 : 0.35), radius: 16, y: 6)
            // In Ruhe: atmender Lichtstreifen unter dem Notch – Pavi wartet auf „Hey Pavi“.
            if mode == .hidden && snap.voiceEnabled {
                RestGlow().frame(width: geometry.notchWidth * 0.46, height: 8)
            }
            Spacer(minLength: 0)
        }
        .frame(width: IslandPanel.size.width, height: IslandPanel.size.height, alignment: .top)
        .animation(.spring(response: 0.42, dampingFraction: 0.78), value: mode)
        .animation(.spring(response: 0.42, dampingFraction: 0.85), value: snap.response.count / 40)
        .animation(.spring(response: 0.42, dampingFraction: 0.85), value: snap.transcript.isEmpty)
    }

    private var shape: IslandShape { IslandShape(ear: ear, radius: 22) }

    /// Tiefschwarz oben (wie der Notch), nach unten in Pavis Nachtblau, mit blauem Schein hinter der Kugel.
    private var background: some View {
        ZStack {
            Color.black
            Group {
                LinearGradient(colors: [.black, Color(red: 0.02, green: 0.07, blue: 0.19)], startPoint: .top, endPoint: .bottom)
                PaviGrid().opacity(0.5)
                RadialGradient(colors: [PaviTheme.accent.opacity(0.32), .clear],
                               center: UnitPoint(x: 0.08, y: 0.05), startRadius: 0, endRadius: 170)
                RadialGradient(colors: [PaviTheme.accentDeep.opacity(0.22), .clear],
                               center: UnitPoint(x: 0.95, y: 0.1), startRadius: 0, endRadius: 150)
                // Blaues Licht, das von unten in die Island strahlt.
                LinearGradient(stops: [.init(color: .clear, location: 0.55), .init(color: PaviTheme.accentDeep.opacity(0.28), location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
            .opacity(mode == .hidden ? 0 : 1)
        }
    }

    /// Wie schnell das Licht um den Rand läuft: beim Denken flink, in Ruhe gemächlich.
    private var rimSpeed: Double {
        switch snap.voiceState {
        case .thinking: return 220
        case .listening, .speaking: return 140
        default: return mode == .hidden ? 45 : 80
        }
    }

    /// Stärke des blauen Scheins um die Island.
    private var glow: Double {
        switch mode {
        case .hidden: return 0.12
        case .voice: return snap.voiceState == .thinking ? 0.35 : 0.5
        default: return 0.25
        }
    }

    /// Platz links neben dem Notch – reicht er, steht dort „Pavi“.
    private var sideSpace: CGFloat { (width - geometry.notchWidth) / 2 - ear }

    // MARK: Bausteine

    /// Linker Flügel: Geste (wenn eine Hand da ist), sonst der erste Timer.
    @ViewBuilder private var leftWing: some View {
        if snap.gesturesRunning && handRecent {
            Image(systemName: snap.poseSymbol)
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(PaviTheme.accent)
                .shadow(color: PaviTheme.accent.opacity(0.8), radius: 4)
            Text(snap.poseText).font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.8)).lineLimit(1)
        } else if let t = snap.timers.first {
            Image(systemName: t.paused ? "pause.fill" : (t.isAlarm ? "alarm.fill" : "timer"))
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(PaviTheme.accent)
                .shadow(color: PaviTheme.accent.opacity(0.8), radius: 4)
            Text(t.label).font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
        }
    }

    /// Rechter Flügel: Countdown des ersten Timers.
    @ViewBuilder private var rightWing: some View {
        if let t = snap.timers.first {
            Text(t.time).font(.system(size: 13.5, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(t.paused ? .white.opacity(0.5) : PaviTheme.accentSoft)
                .shadow(color: PaviTheme.accent.opacity(t.paused ? 0 : 0.6), radius: 5)
            if snap.timers.count > 1 {
                Text("+\(snap.timers.count - 1)").font(.system(size: 10, weight: .semibold)).foregroundStyle(.white.opacity(0.5))
            }
        }
    }

    /// Obere Zeile neben dem Notch (links Kugel, rechts Timer und Pegel).
    private func header(waves: Bool) -> some View {
        HStack(spacing: 7) {
            PaviOrb(state: snap.voiceState).frame(width: 22, height: 22)
            if sideSpace >= 80 { PaviWordmark() }
            Spacer()
            if let t = snap.timers.first {
                Text(t.time).font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(PaviTheme.accentSoft.opacity(0.8))
            }
            if waves {
                WaveBars(active: snap.voiceState == .listening || snap.voiceState == .speaking)
                    .frame(width: 22, height: 11)
            }
            // Wenig Platz (z. B. Kamerabild): „Pavi“ klein rechts neben dem Notch.
            if sideSpace < 80 && sideSpace >= 36 && !waves && snap.timers.isEmpty { PaviWordmark(size: 11) }
        }
        .frame(height: topRow)
    }

    private func warning(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 11)).foregroundStyle(PaviTheme.warn)
            Text(text).font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.9)).fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Inhalt je Zustand

    @ViewBuilder private var content: some View {
        switch mode {
        case .hidden:
            if geometry.artificial {
                // Künstlicher Notch: Pavi wohnt sichtbar darin.
                HStack(spacing: 6) {
                    PaviOrb(state: snap.voiceState).frame(width: 15, height: 15)
                    PaviWordmark(size: 12)
                }
                .frame(maxWidth: .infinity)
                .frame(height: geometry.notchHeight)
            } else {
                HStack(spacing: 0) {
                    PaviOrb(state: snap.voiceState).frame(width: 16, height: 16)
                    Spacer(minLength: geometry.notchWidth)
                    WaveBars(active: false).frame(width: 14, height: 9)
                }
                .frame(height: geometry.notchHeight)
                .padding(.horizontal, ear + 7)
            }
        case .compact:
            HStack(spacing: 6) {
                PaviOrb(state: snap.voiceState).frame(width: 16, height: 16)
                leftWing
                Spacer(minLength: geometry.notchWidth + 8)
                if snap.timers.isEmpty { PaviWordmark(size: 13) } else { rightWing }
            }
            .frame(height: topRow)
            .padding(.horizontal, ear + 12)
            .transition(.opacity)
        case .toast:
            VStack(spacing: 0) {
                header(waves: false)
                if let toast {
                    HStack(spacing: 8) {
                        Image(systemName: toast.symbol).font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                            .frame(width: 22, height: 22)
                            .background(Circle().fill(PaviTheme.gradient))
                            .shadow(color: PaviTheme.accent.opacity(0.8), radius: 6)
                        Text(toast.text).font(.system(size: 13, weight: .medium)).foregroundStyle(.white).lineLimit(1)
                    }
                    .padding(.top, 2)
                    .padding(.bottom, 12)
                }
            }
            .padding(.horizontal, ear + 14)
            .transition(.opacity)
        case .alert:
            VStack(alignment: .leading, spacing: 6) {
                header(waves: false)
                ForEach(snap.errors, id: \.self) { warning($0) }
                    .padding(.bottom, 2)
            }
            .padding(.horizontal, ear + 16)
            .padding(.bottom, 12)
            .transition(.opacity)
        case .camera:
            VStack(spacing: 0) {
                header(waves: false)
                ZStack {
                    camera()
                    LinearGradient(colors: [PaviTheme.accentDeep.opacity(0.2), .black.opacity(0.3)], startPoint: .top, endPoint: .bottom)
                    SkeletonView(points: snap.points, pose: snap.twoHandLabel != nil ? .victory : snap.pose, flipped: snap.flipSkeleton)
                    if !snap.otherPoints.isEmpty {
                        SkeletonView(points: snap.otherPoints, pose: snap.twoHandLabel != nil ? .victory : nil, flipped: snap.flipSkeleton)
                    }
                }
                .frame(width: width - 2 * ear - 20, height: (width - 2 * ear - 20) * 0.75)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(PaviTheme.accent.opacity(0.45), lineWidth: 1))
                .overlay(PaviCorners().padding(7))
                .overlay(alignment: .topLeading) {
                    HStack(spacing: 4) {
                        Circle().fill(PaviTheme.accent).frame(width: 5, height: 5).shadow(color: PaviTheme.accent, radius: 3)
                        Text("PAVI VISION").font(.system(size: 8.5, weight: .heavy, design: .rounded)).tracking(1.2)
                            .foregroundStyle(PaviTheme.accentSoft)
                    }
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(Capsule().fill(.black.opacity(0.55)))
                    .padding(14)
                }
                .shadow(color: PaviTheme.accent.opacity(0.35), radius: 8)
                HStack(spacing: 7) {
                    Image(systemName: snap.poseSymbol)
                        .font(.system(size: 11, weight: .semibold)).foregroundStyle(PaviTheme.accent)
                    Text(snap.poseText).font(.system(size: 12, weight: .medium)).foregroundStyle(.white)
                    Spacer()
                    if snap.disabledGestures > 0 {
                        Text("\(snap.disabledGestures) aus").font(.system(size: 10)).foregroundStyle(.white.opacity(0.5))
                    }
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 9)
            }
            .padding(.horizontal, ear + 10)
            .transition(.opacity)
        case .voice:
            VStack(alignment: .leading, spacing: 0) {
                header(waves: true)
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Text(snap.voiceState.status(name: snap.name, voiceEnabled: snap.voiceEnabled))
                            .font(.system(size: 11.5, weight: .semibold)).foregroundStyle(PaviTheme.accentSoft)
                        if let plugin = snap.plugin {
                            Text(plugin).font(.system(size: 9.5, weight: .semibold))
                                .padding(.horizontal, 6).padding(.vertical, 1.5)
                                .background(Capsule().fill(PaviTheme.accent.opacity(0.25)))
                                .foregroundStyle(PaviTheme.accentSoft)
                        }
                    }
                    if !snap.transcript.isEmpty {
                        Text(snap.transcript).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white).lineLimit(2)
                    }
                    if !snap.activity.isEmpty {
                        Text(snap.activity).font(.system(size: 11)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                    }
                    if !snap.response.isEmpty && snap.voiceState != .listening {
                        Text(snap.response).font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.85)).lineLimit(4)
                    }
                    ForEach(snap.errors, id: \.self) { warning($0) }
                }
                .padding(.top, 4)
                .padding(.bottom, 6)
                PaviWave(state: snap.voiceState)
                    .frame(height: 22)
                    .padding(.horizontal, -6)
                    .padding(.bottom, 6)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, ear + 16)
            .transition(.opacity)
        }
    }
}

// MARK: - Pavi-Elemente

/// Schriftzug „Pavi“ im Verlauf von Hell- zu Himmelblau.
struct PaviWordmark: View {
    var size: CGFloat = 14
    var body: some View {
        Text("Pavi")
            .font(.system(size: size, weight: .bold, design: .rounded))
            .foregroundStyle(LinearGradient(colors: [PaviTheme.accentSoft, PaviTheme.accent], startPoint: .leading, endPoint: .trailing))
            .shadow(color: PaviTheme.accent.opacity(0.6), radius: 5)
    }
}

/// Leuchtende Lichtwelle am unteren Rand: beim Zuhören und Sprechen lebhaft, beim Denken ein ruhiges Gleiten.
struct PaviWave: View {
    let state: VoiceState

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: state == .off || state == .waiting)) { tl in
            Canvas { ctx, size in
                let t = tl.date.timeIntervalSinceReferenceDate
                let level: Double = switch state {
                case .listening: 0.55
                case .speaking: 0.45 + 0.35 * abs(sin(t * 4.3))
                case .thinking: 0.16
                default: 0.06
                }
                let speed: Double = state == .thinking ? 1.6 : 3.2
                let layers: [(freq: Double, phase: Double, amp: Double, color: Color, width: CGFloat)] = [
                    (1.6, 0.0, 1.0, PaviTheme.accent, 2.2),
                    (2.3, 1.7, 0.7, PaviTheme.accentSoft, 1.4),
                    (1.1, 3.1, 0.55, PaviTheme.accentDeep, 1.6),
                ]
                func wave(_ l: (freq: Double, phase: Double, amp: Double, color: Color, width: CGFloat)) -> Path {
                    var p = Path()
                    let steps = 80
                    for i in 0...steps {
                        let x = Double(i) / Double(steps)
                        let envelope = sin(.pi * x)            // Enden laufen flach aus
                        let y = sin(x * .pi * 2 * l.freq + t * speed + l.phase) * envelope * level * l.amp
                        let pt = CGPoint(x: CGFloat(x) * size.width, y: size.height / 2 - CGFloat(y) * size.height / 2)
                        if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
                    }
                    return p
                }
                var glow = ctx
                glow.addFilter(.blur(radius: 4))
                for l in layers {
                    let path = wave(l)
                    glow.stroke(path, with: .color(l.color.opacity(0.7)), lineWidth: l.width * 2.5)
                    ctx.stroke(path, with: .color(l.color.opacity(0.95)), style: StrokeStyle(lineWidth: l.width, lineCap: .round))
                }
            }
        }
    }
}

/// Blauer Rand der Island mit einem Lichtpunkt, der ständig darum herumläuft – Pavis Erkennungszeichen.
struct PaviRim: View {
    let shape: IslandShape
    var intensity: Double = 1
    /// Grad pro Sekunde.
    var speed: Double = 80

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { tl in
            let angle = Angle(degrees: (tl.date.timeIntervalSinceReferenceDate * speed).truncatingRemainder(dividingBy: 360))
            let sweep = AngularGradient(stops: [
                .init(color: .clear, location: 0), .init(color: .clear, location: 0.32),
                .init(color: PaviTheme.accent, location: 0.44), .init(color: .white, location: 0.5),
                .init(color: PaviTheme.accent, location: 0.56), .init(color: .clear, location: 0.68),
                .init(color: .clear, location: 1),
            ], center: .center, angle: angle)
            ZStack {
                shape.stroke(LinearGradient(colors: [PaviTheme.accent.opacity(0.25), PaviTheme.accent.opacity(0.75)],
                                            startPoint: .top, endPoint: .bottom), lineWidth: 1.2)
                shape.stroke(sweep, lineWidth: 3).blur(radius: 3)
                shape.stroke(sweep, lineWidth: 1.4)
            }
            .opacity(intensity)
            // Oben ausblenden: dort geht die Island in den Bildschirmrand über.
            .mask(VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .white], startPoint: .top, endPoint: .bottom).frame(height: 14)
                Color.white
            })
        }
        .allowsHitTesting(false)
    }
}

/// Feines Punktraster im Hintergrund – technisch, aber leise.
struct PaviGrid: View {
    var body: some View {
        Canvas { ctx, size in
            let step: CGFloat = 9
            var y: CGFloat = step / 2
            while y < size.height {
                var x: CGFloat = step / 2
                while x < size.width {
                    ctx.fill(Path(ellipseIn: CGRect(x: x - 0.6, y: y - 0.6, width: 1.2, height: 1.2)),
                             with: .color(PaviTheme.accent.opacity(0.10 + 0.10 * Double(y / size.height))))
                    x += step
                }
                y += step
            }
        }
        .allowsHitTesting(false)
    }
}

/// Blaue Zielecken über dem Kamerabild.
struct PaviCorners: View {
    var length: CGFloat = 14
    var body: some View {
        Canvas { ctx, size in
            let l = length, w = size.width, h = size.height
            var p = Path()
            p.move(to: CGPoint(x: 0, y: l)); p.addLine(to: .zero); p.addLine(to: CGPoint(x: l, y: 0))
            p.move(to: CGPoint(x: w - l, y: 0)); p.addLine(to: CGPoint(x: w, y: 0)); p.addLine(to: CGPoint(x: w, y: l))
            p.move(to: CGPoint(x: w, y: h - l)); p.addLine(to: CGPoint(x: w, y: h)); p.addLine(to: CGPoint(x: w - l, y: h))
            p.move(to: CGPoint(x: l, y: h)); p.addLine(to: CGPoint(x: 0, y: h)); p.addLine(to: CGPoint(x: 0, y: h - l))
            var glow = ctx
            glow.addFilter(.blur(radius: 2.5))
            glow.stroke(p, with: .color(PaviTheme.accent), style: StrokeStyle(lineWidth: 3, lineCap: .round))
            ctx.stroke(p, with: .color(PaviTheme.accentSoft), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
        }
        .allowsHitTesting(false)
    }
}

/// Atmender blauer Lichtstreifen direkt unter dem ruhenden Notch.
struct RestGlow: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 15.0)) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            let breath = 0.5 + 0.5 * sin(t * 1.6)
            ZStack {
                Capsule().fill(PaviTheme.accent.opacity(0.35 + 0.35 * breath)).frame(height: 5).blur(radius: 3)
                Capsule().fill(PaviTheme.accentSoft.opacity(0.25 + 0.45 * breath)).frame(height: 1.5)
            }
        }
        .allowsHitTesting(false)
    }
}

/// Unten abgerundet; oben mit kleinen nach außen gebogenen „Ohren“, damit es aus dem Bildschirmrand zu wachsen scheint.
struct IslandShape: Shape {
    var ear: CGFloat
    var radius: CGFloat

    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height
        let r = min(radius, (h - ear) / 2, (w - 2 * ear) / 2)
        var p = Path()
        p.move(to: CGPoint(x: 0, y: 0))
        p.addQuadCurve(to: CGPoint(x: ear, y: ear), control: CGPoint(x: ear, y: 0))
        p.addLine(to: CGPoint(x: ear, y: h - r))
        p.addQuadCurve(to: CGPoint(x: ear + r, y: h), control: CGPoint(x: ear, y: h))
        p.addLine(to: CGPoint(x: w - ear - r, y: h))
        p.addQuadCurve(to: CGPoint(x: w - ear, y: h - r), control: CGPoint(x: w - ear, y: h))
        p.addLine(to: CGPoint(x: w - ear, y: ear))
        p.addQuadCurve(to: CGPoint(x: w, y: 0), control: CGPoint(x: w - ear, y: 0))
        p.closeSubpath()
        return p
    }
}
