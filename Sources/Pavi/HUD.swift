import AppKit
import AVFoundation
import CoreImage
import PaviCore
import SwiftUI

// MARK: - Fenster

/// Die klickbaren Stellen im HUD: Kamerabild minimieren/aufklappen und HUD ausblenden.
final class HUDHotspot {
    enum Button: String { case camera, hide }
    /// Rahmen in SwiftUI-Koordinaten des HUD (Ursprung oben links), von der Ansicht gemeldet.
    var rects: [Button: CGRect] = [:]
    var onToggle: (() -> Void)?
    var onHide: (() -> Void)?

    func press(_ b: Button) {
        switch b {
        case .camera: onToggle?()
        case .hide: onHide?()
        }
    }
}

struct HotspotKey: PreferenceKey {
    static let defaultValue: [HUDHotspot.Button: CGRect] = [:]
    static func reduce(value: inout [HUDHotspot.Button: CGRect], nextValue: () -> [HUDHotspot.Button: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

/// Schwebendes Fenster oben rechts. Klicks gehen überall hindurch – außer auf die beiden kleinen Knöpfe.
final class HUDPanel: NSPanel {
    static let size = NSSize(width: 290, height: 560)
    let hotspot: HUDHotspot
    private var hoverTimer: Timer?

    init<Content: View>(rootView: Content, hotspot: HUDHotspot) {
        self.hotspot = hotspot
        super.init(contentRect: NSRect(origin: .zero, size: Self.size),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .statusBar
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let host = NSHostingView(rootView: rootView)
        host.frame = contentRect(forFrameRect: frame)
        contentView = host
        reposition()
        // Nur wenn der Zeiger über einem Knopf ist, nimmt das Fenster Klicks an.
        hoverTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
            guard let self, self.isVisible else { return }
            let mouse = NSEvent.mouseLocation
            let over = self.windowRects().contains { self.convertToScreen($0.value).contains(mouse) }
            if self.ignoresMouseEvents == over { self.ignoresMouseEvents = !over }
        }
    }

    private func windowRects() -> [HUDHotspot.Button: CGRect] {
        let h = contentView?.bounds.height ?? Self.size.height
        return hotspot.rects.mapValues { r in
            CGRect(x: r.minX, y: h - r.maxY, width: r.width, height: r.height).insetBy(dx: -4, dy: -4)
        }
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown || event.type == .leftMouseUp,
           let hit = windowRects().first(where: { $0.value.contains(event.locationInWindow) }) {
            if event.type == .leftMouseUp { hotspot.press(hit.key) }
            return
        }
        super.sendEvent(event)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func reposition() {
        guard let screen = NSScreen.main else { return }
        let v = screen.visibleFrame
        setFrameOrigin(NSPoint(x: v.maxX - frame.width - 8, y: v.maxY - frame.height - 6))
    }
}

// MARK: - Farben & Formen

/// Türkis-grünes, kantiges „KI-Interface“.
enum PaviTheme {
    static let accent = Color(red: 0.12, green: 0.93, blue: 0.78)
    static let accentDeep = Color(red: 0.03, green: 0.62, blue: 0.55)
    static let text = Color(red: 0.84, green: 1.0, blue: 0.96)
    static let textDim = Color(red: 0.52, green: 0.78, blue: 0.73)
    static let panel = Color(red: 0.010, green: 0.055, blue: 0.052).opacity(0.88)
    static let warn = Color(red: 1.0, green: 0.74, blue: 0.32)

    static func mono(_ size: CGFloat, _ weight: Font.Weight = .medium) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
}

/// Rechteck mit abgeschrägter Ecke oben links und unten rechts.
struct Chamfer: Shape {
    var cut: CGFloat = 10
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX + cut, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - cut))
        p.addLine(to: CGPoint(x: r.maxX - cut, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.minY + cut))
        p.closeSubpath()
        return p
    }
}

/// Helle Eckwinkel (oben rechts, unten links) als Akzent.
struct CornerTicks: Shape {
    var length: CGFloat = 12
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.maxX - length, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY + length))
        p.move(to: CGPoint(x: r.minX, y: r.maxY - length))
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX + length, y: r.maxY))
        return p
    }
}

/// Zielerfassungs-Winkel in allen vier Ecken (für das Kamerabild).
struct Reticle: Shape {
    var length: CGFloat = 14
    var inset: CGFloat = 6
    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: inset, dy: inset)
        var p = Path()
        for (corner, dx, dy) in [(CGPoint(x: r.minX, y: r.minY), 1.0, 1.0), (CGPoint(x: r.maxX, y: r.minY), -1.0, 1.0),
                                 (CGPoint(x: r.minX, y: r.maxY), 1.0, -1.0), (CGPoint(x: r.maxX, y: r.maxY), -1.0, -1.0)] {
            p.move(to: CGPoint(x: corner.x + dx * length, y: corner.y))
            p.addLine(to: corner)
            p.addLine(to: CGPoint(x: corner.x, y: corner.y + dy * length))
        }
        return p
    }
}

extension View {
    func paviPanel(cut: CGFloat = 10) -> some View {
        self
            .background(Chamfer(cut: cut).fill(PaviTheme.panel))
            .overlay(Chamfer(cut: cut).stroke(PaviTheme.accent.opacity(0.28), lineWidth: 1))
            .overlay(CornerTicks().stroke(PaviTheme.accent, lineWidth: 1.6))
            .shadow(color: PaviTheme.accent.opacity(0.22), radius: 10)
    }
}

// MARK: - Daten für die Anzeige

/// Alles, was das HUD zeigt – unabhängig von Kamera und Mikrofon (so lässt es sich auch als Bild rendern).
struct HUDSnapshot {
    var name: String
    var voiceState: VoiceState
    var voiceEnabled: Bool
    var gesturesRunning: Bool
    var showCamera: Bool
    var showAvatar: Bool = true
    var handVisible: Bool
    var pose: Pose?
    var dragging: Bool
    var points: [Joint: CGPoint]
    /// Zweite Hand (nur bei der ✌️✌️-Geste).
    var otherPoints: [Joint: CGPoint] = [:]
    /// Fortschritt der Zwei-Hand-Geste, z. B. „✌️✌️ REIN 1/3“.
    var twoHandLabel: String? = nil
    /// Laufende Timer/Wecker: (Zeit, Beschriftung)
    var timers: [HUDTimer] = []
    /// Skelett horizontal spiegeln, wenn Anzeige und Erkennung unterschiedlich gespiegelt sind.
    var flipSkeleton: Bool = false
    var disabledGestures: Int
    var transcript: String
    var activity: String
    var response: String
    var errors: [String]
    var heard: String?
    var metrics: HandMetrics?
}

struct HUDTimer: Identifiable {
    var id: UUID
    var time: String
    var label: String
    var isAlarm: Bool
    var paused: Bool = false
}

// MARK: - Live-Ansicht

struct HUDView: View {
    @ObservedObject var gestures: GestureController
    @ObservedObject var voice: VoiceAssistant
    @ObservedObject var settings: AppSettings
    @ObservedObject var timers: TimerCenter
    let hotspot: HUDHotspot

    var body: some View {
        HUDBody(snap: snapshot) {
            CameraPreview(session: gestures.tracker.session, mirrored: settings.mirrorPreview)
        }
        .onPreferenceChange(HotspotKey.self) { rects in hotspot.rects = rects }
    }

    private var twoHandLabel: String? {
        if let fired = gestures.scissorsFiredAt, Date().timeIntervalSince(fired) < 1.5 { return "✌️✌️ WEBSITE ↗" }
        switch gestures.scissorsStage {
        case .idle: return nil
        case .ready: return "✌️✌️ BEREIT · REIN"
        case .firstIn: return "✌️✌️ 1/3 · RAUS"
        case .out: return "✌️✌️ 2/3 · REIN"
        }
    }

    private var snapshot: HUDSnapshot {
        var errors: [String] = []
        if settings.gesturesEnabled, let e = gestures.errorMessage { errors.append(e) }
        if settings.voiceEnabled, let e = voice.errorMessage { errors.append(e) }
        return HUDSnapshot(
            name: settings.trimmedName,
            voiceState: voice.state,
            voiceEnabled: settings.voiceEnabled,
            gesturesRunning: settings.gesturesEnabled && gestures.running,
            showCamera: settings.showPreview,
            showAvatar: settings.showAvatar,
            handVisible: gestures.status.handVisible,
            pose: gestures.status.pose,
            dragging: gestures.status.dragging,
            points: gestures.points,
            otherPoints: gestures.otherPoints,
            twoHandLabel: twoHandLabel,
            timers: timers.timers.map { t in
                HUDTimer(id: t.id,
                         time: t.isAlarm ? VoiceAssistant.clockText(t.end).uppercased() : TimeFormat.clock(timers.remaining(t)),
                         label: (t.label ?? (t.isAlarm ? "Wecker" : "Timer")).uppercased(),
                         isAlarm: t.isAlarm, paused: t.isPaused)
            },
            flipSkeleton: settings.mirrorPreview != settings.mirrorCamera,
            disabledGestures: settings.disabledGestures.count,
            transcript: voice.transcript,
            activity: voice.activity,
            response: voice.response,
            errors: errors,
            heard: settings.showDebug && voice.state == .waiting ? voice.heardWhileWaiting : nil,
            metrics: settings.showDebug ? gestures.status.metrics : nil)
    }
}

// MARK: - Darstellung

struct HUDBody<Camera: View>: View {
    let snap: HUDSnapshot
    @ViewBuilder let camera: () -> Camera

    private let width: CGFloat = 266

    var body: some View {
        VStack(alignment: .trailing, spacing: 8) {
            coreBar
            ForEach(snap.timers) { timerChip($0) }
            if snap.gesturesRunning && snap.showCamera {
                cameraCard
            } else if snap.gesturesRunning {
                gestureChip
            }
            ForEach(snap.errors, id: \.self) { warning($0) }
            if let heard = snap.heard {
                Text("GEHÖRT › \(heard.isEmpty ? "—" : heard)")
                    .font(PaviTheme.mono(10))
                    .foregroundStyle(PaviTheme.textDim)
                    .padding(8)
                    .frame(width: width, alignment: .leading)
                    .paviPanel(cut: 6)
            }
            if showVoice { voiceCard }
            Spacer(minLength: 0)
        }
        .padding(.top, 2)
        .padding(.trailing, 10)
        .frame(width: HUDPanel.size.width, height: HUDPanel.size.height, alignment: .topTrailing)
        .animation(.easeOut(duration: 0.25), value: snap.voiceState)
    }

    private var showVoice: Bool { snap.voiceState != .off && snap.voiceState != .waiting }

    private var nameUpper: String { snap.name.uppercased() }

    private var statusLine: String {
        let who = nameUpper.isEmpty ? "" : ", \(nameUpper)"
        switch snap.voiceState {
        case .off: return snap.voiceEnabled ? "STARTE …" : "STANDBY\(who)"
        case .waiting: return "BEREIT\(who)"
        case .listening: return "ICH HÖRE\(who)"
        case .thinking: return "VERARBEITE …"
        case .speaking: return "ANTWORTE"
        }
    }

    // Kopfzeile mit Kern – immer sichtbar.
    private var coreBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .trailing, spacing: 4) {
                Text("P A V I")
                    .font(PaviTheme.mono(13, .bold))
                    .foregroundStyle(PaviTheme.accent)
                    .shadow(color: PaviTheme.accent.opacity(0.8), radius: 4)
                Text(statusLine)
                    .font(PaviTheme.mono(10))
                    .tracking(1.2)
                    .foregroundStyle(PaviTheme.text)
                    .lineLimit(1)
                HStack(spacing: 8) {
                    hideButton
                    indicator("GESTEN", on: snap.gesturesRunning)
                    indicator("STIMME", on: snap.voiceEnabled)
                }
            }
            if snap.showAvatar {
                PaviAvatar(state: snap.voiceState).frame(width: 72, height: 72)
            } else {
                CoreOrb(state: snap.voiceState).frame(width: 50, height: 50)
            }
        }
        .padding(.vertical, 9)
        .padding(.leading, 14)
        .padding(.trailing, 10)
        .paviPanel(cut: 12)
    }

    private func indicator(_ label: String, on: Bool) -> some View {
        HStack(spacing: 4) {
            Rectangle()
                .fill(on ? PaviTheme.accent : PaviTheme.textDim.opacity(0.3))
                .frame(width: 5, height: 5)
                .shadow(color: on ? PaviTheme.accent : .clear, radius: 3)
            Text(label).font(PaviTheme.mono(8, .semibold)).tracking(1)
                .foregroundStyle(on ? PaviTheme.textDim : PaviTheme.textDim.opacity(0.4))
        }
    }

    private var poseText: String {
        if let two = snap.twoHandLabel { return two }
        guard snap.handVisible else { return "KEINE HAND" }
        var s = (snap.pose?.label ?? "…").uppercased()
        if snap.dragging { s += " · ZIEHT" }
        return s
    }

    private var cameraCard: some View {
        VStack(spacing: 0) {
            ZStack {
                camera()
                PaviTheme.accentDeep.opacity(0.10)
                Scanlines()
                SkeletonView(points: snap.points, pose: snap.twoHandLabel != nil ? .victory : snap.pose, flipped: snap.flipSkeleton)
                if !snap.otherPoints.isEmpty {
                    SkeletonView(points: snap.otherPoints, pose: snap.twoHandLabel != nil ? .victory : nil, flipped: snap.flipSkeleton)
                }
                Reticle().stroke(PaviTheme.accent.opacity(0.85), lineWidth: 1.2)
                VStack {
                    HStack {
                        Text("OPTIK").font(PaviTheme.mono(8, .semibold)).tracking(1.5)
                        Spacer()
                        Circle().fill(PaviTheme.accent).frame(width: 5, height: 5)
                            .shadow(color: PaviTheme.accent, radius: 3)
                        Text("LIVE").font(PaviTheme.mono(8, .semibold)).tracking(1.5)
                    }
                    Spacer()
                }
                .foregroundStyle(PaviTheme.accent)
                .padding(.horizontal, 26).padding(.top, 12)
            }
            .frame(width: width - 12, height: (width - 12) * 0.75)
            .clipShape(Chamfer(cut: 8))
            .padding(.top, 6)

            HStack(spacing: 6) {
                Rectangle()
                    .fill(snap.handVisible ? PaviTheme.accent : PaviTheme.textDim.opacity(0.4))
                    .frame(width: 2, height: 11)
                Text(poseText).font(PaviTheme.mono(10, .semibold)).tracking(1.2)
                    .foregroundStyle(snap.handVisible ? PaviTheme.text : PaviTheme.textDim)
                Spacer()
                if snap.disabledGestures > 0 {
                    Text("\(snap.disabledGestures) AUS").font(PaviTheme.mono(9)).foregroundStyle(PaviTheme.textDim)
                }
                toggleButton(expanded: true)
            }
            .padding(.horizontal, 12).padding(.vertical, 7)

            if let m = snap.metrics {
                debugLine(m).padding(.horizontal, 12).padding(.bottom, 7)
            }
        }
        .frame(width: width)
        .paviPanel()
    }

    private func timerChip(_ t: HUDTimer) -> some View {
        HStack(spacing: 8) {
            Image(systemName: t.paused ? "pause.fill" : (t.isAlarm ? "alarm" : "timer"))
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(PaviTheme.accent)
            Text(t.time).font(PaviTheme.mono(12, .bold)).monospacedDigit()
                .foregroundStyle(t.paused ? PaviTheme.textDim : PaviTheme.text)
            Text(t.label).font(PaviTheme.mono(9, .semibold)).tracking(1).foregroundStyle(PaviTheme.textDim).lineLimit(1)
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .paviPanel(cut: 6)
    }

    private var gestureChip: some View {
        HStack(spacing: 6) {
            Rectangle().fill(snap.handVisible ? PaviTheme.accent : PaviTheme.textDim.opacity(0.4)).frame(width: 2, height: 11)
            Text(poseText).font(PaviTheme.mono(10, .semibold)).tracking(1.2).foregroundStyle(PaviTheme.text)
            toggleButton(expanded: false).padding(.leading, 4)
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
        .paviPanel(cut: 6)
    }

    /// Minimieren (–) bzw. Kamerabild aufklappen (+). Klickbar, auch mit dem Gesten-Zeiger.
    private func toggleButton(expanded: Bool) -> some View {
        hudButton(expanded ? "minus" : "plus", size: 16, id: .camera)
    }

    /// Blendet das ganze HUD aus (zurück mit ⌃⌥ A, über das Menü oder „HUD einblenden“).
    private var hideButton: some View {
        hudButton("xmark", size: 11, id: .hide)
    }

    private func hudButton(_ symbol: String, size: CGFloat, id: HUDHotspot.Button) -> some View {
        ZStack {
            Rectangle().fill(PaviTheme.accent.opacity(0.12))
            Rectangle().stroke(PaviTheme.accent.opacity(0.7), lineWidth: 1)
            Image(systemName: symbol)
                .font(.system(size: size * 0.5, weight: .bold))
                .foregroundStyle(PaviTheme.accent)
        }
        .frame(width: size, height: size)
        .background(GeometryReader { g in
            Color.clear.preference(key: HotspotKey.self, value: [id: g.frame(in: .global)])
        })
    }

    private func debugLine(_ m: HandMetrics) -> some View {
        let r = [Finger.index, .middle, .ring, .little].map { String(format: "%.2f", m.reach[$0] ?? 0) }.joined(separator: " ")
        return Text("REACH \(r)\nPINCH \(String(format: "%.2f", m.thumbIndex)) / \(String(format: "%.2f", m.thumbMiddle))  DAUMEN \(String(format: "%.2f", m.thumbOut))")
            .font(PaviTheme.mono(9))
            .foregroundStyle(PaviTheme.textDim)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var voiceCard: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Rectangle().fill(PaviTheme.accent).frame(width: 2, height: 11)
                Text(voiceHeader).font(PaviTheme.mono(10, .semibold)).tracking(1.5).foregroundStyle(PaviTheme.accent)
                Spacer()
                WaveBars(active: snap.voiceState == .listening || snap.voiceState == .speaking)
                    .frame(width: 34, height: 12)
            }
            if !snap.transcript.isEmpty {
                Text("„\(snap.transcript)“").font(.system(size: 13, weight: .medium)).foregroundStyle(PaviTheme.text)
            }
            if !snap.activity.isEmpty {
                Text("› \(snap.activity.uppercased())").font(PaviTheme.mono(9)).foregroundStyle(PaviTheme.textDim)
            }
            if !snap.response.isEmpty && snap.voiceState != .listening {
                Text(snap.response).font(.system(size: 12.5)).foregroundStyle(PaviTheme.text.opacity(0.82)).lineLimit(8)
            }
        }
        .padding(12)
        .frame(width: width, alignment: .leading)
        .paviPanel()
    }

    private var voiceHeader: String {
        switch snap.voiceState {
        case .listening: "EINGABE"
        case .thinking: "ANALYSE"
        case .speaking: "AUSGABE"
        default: "STIMME"
        }
    }

    private func warning(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Rectangle().fill(PaviTheme.warn).frame(width: 2).frame(maxHeight: .infinity)
            Text(text).font(.system(size: 11.5)).foregroundStyle(PaviTheme.text)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(10)
        .frame(width: width, alignment: .leading)
        .paviPanel(cut: 6)
    }
}

// MARK: - Kern

/// Pulsierender Kern mit rotierenden Segmenten; Tempo und Puls folgen dem Assistenten-Zustand.
struct CoreOrb: View {
    let state: VoiceState

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { tl in
            Canvas { ctx, size in
                draw(ctx, size: size, t: tl.date.timeIntervalSinceReferenceDate)
            }
        }
    }

    private func draw(_ ctx: GraphicsContext, size: CGSize, t: Double) {
        let c = CGPoint(x: size.width / 2, y: size.height / 2)
        let R = min(size.width, size.height) / 2
        let accent = PaviTheme.accent
        let (speed, pulse, dim): (Double, Double, Double) = switch state {
        case .off: (0.15, 0.03 * sin(t * 1.2), 0.45)
        case .waiting: (0.45, 0.06 * sin(t * 2.0), 1)
        case .listening: (1.3, 0.16 * sin(t * 7.0), 1)
        case .thinking: (2.8, 0.08 * sin(t * 4.0), 1)
        case .speaking: (0.9, 0.22 * abs(sin(t * 8.5)) * (0.6 + 0.4 * sin(t * 2.3)), 1)
        }
        var g = ctx
        g.opacity = dim

        func ring(_ r: CGFloat) -> Path { Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)) }
        func arc(_ r: CGFloat, from a: Double, length l: Double) -> Path {
            var p = Path()
            p.addArc(center: c, radius: r, startAngle: .radians(a), endAngle: .radians(a + l), clockwise: false)
            return p
        }

        // äußerer Haarring
        g.stroke(ring(R - 1), with: .color(accent.opacity(0.22)), lineWidth: 1)
        // rotierende Segmente
        let rot = t * speed
        for i in 0..<3 {
            let a = rot + Double(i) * 2 * .pi / 3
            g.stroke(arc(R - 5, from: a, length: 1.25), with: .color(accent.opacity(0.9)), style: StrokeStyle(lineWidth: 2, lineCap: .butt))
        }
        // gegenläufige Skala
        let rot2 = -t * speed * 0.6
        for i in 0..<16 {
            let a = rot2 + Double(i) * .pi / 8
            g.stroke(arc(R - 11, from: a, length: 0.12), with: .color(accent.opacity(0.45)), lineWidth: 1.5)
        }
        // Wellen beim Zuhören
        if state == .listening {
            let core = R * 0.28
            for k in 0..<2 {
                let f = (t * 1.1 + Double(k) * 0.5).truncatingRemainder(dividingBy: 1)
                g.stroke(ring(core + CGFloat(f) * (R - 12 - core)), with: .color(accent.opacity(0.6 * (1 - f))), lineWidth: 1)
            }
        }
        // Kern mit Glühen
        let core = R * 0.28 * CGFloat(1 + pulse)
        g.fill(ring(core * 2.1), with: .radialGradient(Gradient(colors: [accent.opacity(0.45), accent.opacity(0)]),
                                                       center: c, startRadius: 0, endRadius: core * 2.1))
        g.fill(ring(core), with: .radialGradient(Gradient(colors: [.white, accent, PaviTheme.accentDeep]),
                                                 center: c, startRadius: 0, endRadius: core))
    }
}

/// Kleine Pegelbalken (dekorativ, beim Zuhören/Sprechen bewegt).
struct WaveBars: View {
    let active: Bool
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20.0, paused: !active)) { tl in
            Canvas { ctx, size in
                let t = tl.date.timeIntervalSinceReferenceDate
                let n = 7
                let w = size.width / CGFloat(n * 2 - 1)
                for i in 0..<n {
                    let v = active ? 0.25 + 0.75 * abs(sin(t * 6 + Double(i) * 0.9) * sin(t * 2.1 + Double(i))) : 0.15
                    let h = max(2, size.height * CGFloat(v))
                    let rect = CGRect(x: CGFloat(i) * 2 * w, y: (size.height - h) / 2, width: w, height: h)
                    ctx.fill(Path(rect), with: .color(PaviTheme.accent.opacity(active ? 0.9 : 0.4)))
                }
            }
        }
    }
}

/// Feine Rasterzeilen über dem Kamerabild.
struct Scanlines: View {
    var body: some View {
        Canvas { ctx, size in
            var y: CGFloat = 0
            while y < size.height {
                ctx.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 1)), with: .color(.black.opacity(0.22)))
                y += 3
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Kamera

/// Live-Kamerabild, türkis eingefärbt.
struct CameraPreview: NSViewRepresentable {
    let session: AVCaptureSession
    let mirrored: Bool

    final class PreviewView: NSView {
        let previewLayer = AVCaptureVideoPreviewLayer()
        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layerUsesCoreImageFilters = true
            previewLayer.videoGravity = .resizeAspectFill
            if let tint = CIFilter(name: "CIColorMonochrome", parameters: [
                kCIInputColorKey: CIColor(red: 0.10, green: 0.95, blue: 0.80),
                kCIInputIntensityKey: 1.0,
            ]) {
                previewLayer.filters = [tint]
            }
            layer = previewLayer
        }
        required init?(coder: NSCoder) { fatalError() }
    }

    func makeNSView(context: Context) -> PreviewView {
        let v = PreviewView()
        v.previewLayer.session = session
        return v
    }

    func updateNSView(_ v: PreviewView, context: Context) {
        if let c = v.previewLayer.connection, c.isVideoMirroringSupported {
            c.automaticallyAdjustsVideoMirroring = false
            c.isVideoMirrored = mirrored
        }
    }
}

/// Hand-Skelett mit Leuchten.
struct SkeletonView: View {
    let points: [Joint: CGPoint]
    let pose: Pose?
    var flipped: Bool = false

    private static let chains: [[Joint]] = [
        [.wrist, .thumbCMC, .thumbMP, .thumbIP, .thumbTip],
        [.wrist, .indexMCP, .indexPIP, .indexDIP, .indexTip],
        [.wrist, .middleMCP, .middlePIP, .middleDIP, .middleTip],
        [.wrist, .ringMCP, .ringPIP, .ringDIP, .ringTip],
        [.wrist, .littleMCP, .littlePIP, .littleDIP, .littleTip],
        [.indexMCP, .middleMCP, .ringMCP, .littleMCP],
    ]

    var body: some View {
        Canvas { ctx, size in
            func pt(_ j: Joint) -> CGPoint? {
                guard let p = points[j] else { return nil }
                return CGPoint(x: (flipped ? 1 - p.x : p.x) * size.width, y: p.y * size.height)
            }
            let accent = PaviTheme.accent
            var bones = Path()
            for chain in Self.chains {
                var started = false
                for j in chain {
                    guard let p = pt(j) else { started = false; continue }
                    if started { bones.addLine(to: p) } else { bones.move(to: p); started = true }
                }
            }
            ctx.stroke(bones, with: .color(accent.opacity(0.25)), lineWidth: 6)
            ctx.stroke(bones, with: .color(accent), lineWidth: 1.4)

            // Aktive Fingerspitzen hervorheben (Klick / Rechtsklick).
            let hot: Set<Joint> = switch pose {
            case .pinchIndex?: [.thumbTip, .indexTip]
            case .pinchMiddle?: [.thumbTip, .middleTip]
            case .victory?: [.indexTip, .middleTip]
            case .phone?: [.thumbTip, .littleTip]
            case .zoom?: [.thumbTip, .indexTip]
            default: []
            }
            for j in Joint.allCases {
                guard let p = pt(j) else { continue }
                let isHot = hot.contains(j)
                let r: CGFloat = isHot ? 4.5 : 2.2
                if isHot {
                    ctx.fill(Path(ellipseIn: CGRect(x: p.x - 9, y: p.y - 9, width: 18, height: 18)), with: .color(accent.opacity(0.35)))
                }
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)),
                         with: .color(isHot ? .white : accent))
            }
        }
    }
}
