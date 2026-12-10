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

/// Modernes, ruhiges Design: dunkle Glas-Karten, Himmelblau als Akzent, SF-Schrift.
enum PaviTheme {
    static let accent = Color(red: 0.36, green: 0.70, blue: 1.0)       // Himmelblau
    static let accentDeep = Color(red: 0.16, green: 0.45, blue: 0.96)
    static let accentSoft = Color(red: 0.66, green: 0.86, blue: 1.0)
    static let text = Color.white
    static let textDim = Color.white.opacity(0.62)
    static let panel = Color(red: 0.06, green: 0.08, blue: 0.13).opacity(0.88)
    static let stroke = Color.white.opacity(0.09)
    static let warn = Color(red: 1.0, green: 0.72, blue: 0.30)
    static let gradient = LinearGradient(colors: [accent, accentDeep], startPoint: .topLeading, endPoint: .bottomTrailing)
}

extension View {
    /// Abgerundete, leicht durchscheinende Karte.
    func paviCard(radius: CGFloat = 16) -> some View {
        self
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(PaviTheme.panel))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(PaviTheme.stroke, lineWidth: 1))
            .shadow(color: .black.opacity(0.35), radius: 14, y: 5)
    }
}

// MARK: - Daten für die Anzeige

/// Alles, was HUD und Dynamic Island zeigen – unabhängig von Kamera und Mikrofon (so lässt es sich auch als Bild rendern).
struct HUDSnapshot {
    var name: String
    var voiceState: VoiceState
    var voiceEnabled: Bool
    var gesturesRunning: Bool
    var showCamera: Bool
    /// Sprache und Timer zeigt die Dynamic Island – dann nicht doppelt im HUD.
    var islandActive: Bool = false
    var handVisible: Bool
    var pose: Pose?
    var dragging: Bool
    var points: [Joint: CGPoint]
    /// Zweite Hand (nur bei der ✌️✌️-Geste).
    var otherPoints: [Joint: CGPoint] = [:]
    /// Fortschritt der Zwei-Hand-Geste, z. B. „✌️✌️ Rein 1/3“.
    var twoHandLabel: String? = nil
    /// Laufende Timer/Wecker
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
    /// Aktives Plugin für die App im Vordergrund (z. B. „Blender“).
    var plugin: String? = nil
}

struct HUDTimer: Identifiable {
    var id: UUID
    var time: String
    var label: String
    var isAlarm: Bool
    var paused: Bool = false
}

extension VoiceState {
    /// Kurzer Statustext für HUD und Island.
    func status(name: String, voiceEnabled: Bool) -> String {
        let who = name.isEmpty ? "" : ", \(name)"
        switch self {
        case .off: return voiceEnabled ? "Starte …" : "Pausiert"
        case .waiting: return "Bereit\(who)"
        case .listening: return "Ich höre\(who)"
        case .thinking: return "Denke nach …"
        case .speaking: return "Antworte"
        }
    }
}

// MARK: - Live-Ansicht

struct HUDView: View {
    @ObservedObject var gestures: GestureController
    @ObservedObject var voice: VoiceAssistant
    @ObservedObject var settings: AppSettings
    @ObservedObject var timers: TimerCenter
    @ObservedObject var plugins: PluginManager
    let hotspot: HUDHotspot

    var body: some View {
        HUDBody(snap: HUDSnapshot.live(gestures: gestures, voice: voice, settings: settings, timers: timers, plugins: plugins)) {
            CameraPreview(session: gestures.tracker.session, mirrored: settings.mirrorPreview)
        }
        .onPreferenceChange(HotspotKey.self) { rects in hotspot.rects = rects }
    }
}

extension HUDSnapshot {
    static func live(gestures: GestureController, voice: VoiceAssistant, settings: AppSettings,
                     timers: TimerCenter, plugins: PluginManager) -> HUDSnapshot {
        var errors: [String] = []
        if settings.gesturesEnabled, let e = gestures.errorMessage { errors.append(e) }
        if settings.voiceEnabled, let e = voice.errorMessage { errors.append(e) }
        var twoHand: String? {
            if let fired = gestures.scissorsFiredAt, Date().timeIntervalSince(fired) < 1.5 { return "✌️✌️ Website ↗" }
            switch gestures.scissorsStage {
            case .idle: return nil
            case .ready: return "✌️✌️ Bereit · rein"
            case .firstIn: return "✌️✌️ 1/3 · raus"
            case .out: return "✌️✌️ 2/3 · rein"
            }
        }
        return HUDSnapshot(
            name: settings.trimmedName,
            voiceState: voice.state,
            voiceEnabled: settings.voiceEnabled,
            gesturesRunning: settings.gesturesEnabled && gestures.running,
            showCamera: settings.showPreview,
            islandActive: settings.showIsland,
            handVisible: gestures.status.handVisible,
            pose: gestures.status.pose,
            dragging: gestures.status.dragging,
            points: gestures.points,
            otherPoints: gestures.otherPoints,
            twoHandLabel: twoHand,
            timers: timers.timers.map { t in
                HUDTimer(id: t.id,
                         time: t.isAlarm ? VoiceAssistant.clockText(t.end) : TimeFormat.clock(timers.remaining(t)),
                         label: t.label ?? (t.isAlarm ? "Wecker" : "Timer"),
                         isAlarm: t.isAlarm, paused: t.isPaused)
            },
            flipSkeleton: settings.mirrorPreview != settings.mirrorCamera,
            disabledGestures: settings.disabledGestures.count,
            transcript: voice.transcript,
            activity: voice.activity,
            response: voice.response,
            errors: errors,
            heard: settings.showDebug && voice.state == .waiting ? voice.heardWhileWaiting : nil,
            metrics: settings.showDebug ? gestures.status.metrics : nil,
            plugin: plugins.activePlugin?.name)
    }
}

// MARK: - Darstellung

struct HUDBody<Camera: View>: View {
    let snap: HUDSnapshot
    @ViewBuilder let camera: () -> Camera

    private let width: CGFloat = 266

    var body: some View {
        VStack(alignment: .trailing, spacing: 8) {
            header
            if !snap.islandActive {
                ForEach(snap.timers) { timerChip($0) }
            }
            if snap.gesturesRunning && snap.showCamera {
                cameraCard
            } else if snap.gesturesRunning {
                gestureChip
            }
            ForEach(snap.errors, id: \.self) { warning($0) }
            if let heard = snap.heard {
                Text("Gehört: \(heard.isEmpty ? "—" : heard)")
                    .font(.system(size: 11))
                    .foregroundStyle(PaviTheme.textDim)
                    .padding(10)
                    .frame(width: width, alignment: .leading)
                    .paviCard(radius: 12)
            }
            if showVoice { voiceCard }
            Spacer(minLength: 0)
        }
        .padding(.top, 4)
        .padding(.trailing, 10)
        .frame(width: HUDPanel.size.width, height: HUDPanel.size.height, alignment: .topTrailing)
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: snap.voiceState)
    }

    private var showVoice: Bool { !snap.islandActive && snap.voiceState != .off && snap.voiceState != .waiting }

    // Kopfzeile: Pavi-Kugel, Name, Status, Schalter-Anzeigen, Ausblenden.
    private var header: some View {
        HStack(spacing: 10) {
            PaviOrb(state: snap.voiceState).frame(width: 30, height: 30)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text("Pavi").font(.system(size: 13, weight: .semibold)).foregroundStyle(PaviTheme.text)
                    if let plugin = snap.plugin {
                        Text(plugin).font(.system(size: 9.5, weight: .semibold))
                            .padding(.horizontal, 6).padding(.vertical, 1.5)
                            .background(Capsule().fill(PaviTheme.accent.opacity(0.22)))
                            .foregroundStyle(PaviTheme.accentSoft)
                    }
                }
                Text(snap.voiceState.status(name: snap.name, voiceEnabled: snap.voiceEnabled))
                    .font(.system(size: 11)).foregroundStyle(PaviTheme.textDim).lineLimit(1)
            }
            Spacer(minLength: 4)
            indicator("hand.raised.fill", on: snap.gesturesRunning)
            indicator("mic.fill", on: snap.voiceEnabled)
            hudButton("xmark", size: 18, id: .hide)
        }
        .padding(.vertical, 8)
        .padding(.leading, 9)
        .padding(.trailing, 9)
        .frame(width: width)
        .paviCard(radius: 18)
    }

    private func indicator(_ symbol: String, on: Bool) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(on ? PaviTheme.accent : PaviTheme.textDim.opacity(0.35))
            .frame(width: 16)
    }

    private var poseText: String {
        if let two = snap.twoHandLabel { return two }
        guard snap.handVisible else { return "Keine Hand" }
        var s = snap.pose?.label ?? "…"
        if snap.dragging { s += " · zieht" }
        return s
    }

    private var poseSymbol: String {
        guard snap.handVisible else { return "hand.raised.slash" }
        switch snap.pose {
        case .pinchIndex?, .pinchMiddle?: return "hand.tap.fill"
        case .victory?: return "scroll"
        case .fist?: return "pause.circle.fill"
        case .phone?: return "waveform"
        case .zoom?: return "plus.magnifyingglass"
        case .openPalm?: return "hand.raised.fingers.spread.fill"
        default: return "cursorarrow.motionlines"
        }
    }

    private var cameraCard: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .topLeading) {
                camera()
                LinearGradient(colors: [PaviTheme.accentDeep.opacity(0.25), .black.opacity(0.35)], startPoint: .top, endPoint: .bottom)
                SkeletonView(points: snap.points, pose: snap.twoHandLabel != nil ? .victory : snap.pose, flipped: snap.flipSkeleton)
                if !snap.otherPoints.isEmpty {
                    SkeletonView(points: snap.otherPoints, pose: snap.twoHandLabel != nil ? .victory : nil, flipped: snap.flipSkeleton)
                }
                HStack(spacing: 5) {
                    Circle().fill(Color.red.opacity(0.9)).frame(width: 6, height: 6)
                    Text("Live").font(.system(size: 10, weight: .semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(Capsule().fill(.black.opacity(0.45)))
                .padding(8)
            }
            .frame(width: width - 12, height: (width - 12) * 0.75)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .padding(.top, 6)

            HStack(spacing: 7) {
                Image(systemName: poseSymbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(snap.handVisible ? PaviTheme.accent : PaviTheme.textDim)
                    .frame(width: 16)
                Text(poseText).font(.system(size: 12, weight: .medium))
                    .foregroundStyle(snap.handVisible ? PaviTheme.text : PaviTheme.textDim)
                Spacer()
                if snap.disabledGestures > 0 {
                    Text("\(snap.disabledGestures) aus").font(.system(size: 10)).foregroundStyle(PaviTheme.textDim)
                }
                hudButton("minus", size: 18, id: .camera)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)

            if let m = snap.metrics {
                debugLine(m).padding(.horizontal, 12).padding(.bottom, 8)
            }
        }
        .frame(width: width)
        .paviCard()
    }

    private func timerChip(_ t: HUDTimer) -> some View {
        HStack(spacing: 8) {
            Image(systemName: t.paused ? "pause.fill" : (t.isAlarm ? "alarm.fill" : "timer"))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(PaviTheme.accent)
            Text(t.time).font(.system(size: 13, weight: .semibold).monospacedDigit())
                .foregroundStyle(t.paused ? PaviTheme.textDim : PaviTheme.text)
            Text(t.label).font(.system(size: 11)).foregroundStyle(PaviTheme.textDim).lineLimit(1)
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
        .paviCard(radius: 14)
    }

    private var gestureChip: some View {
        HStack(spacing: 7) {
            Image(systemName: poseSymbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(snap.handVisible ? PaviTheme.accent : PaviTheme.textDim)
            Text(poseText).font(.system(size: 12, weight: .medium)).foregroundStyle(PaviTheme.text)
            hudButton("plus", size: 18, id: .camera).padding(.leading, 2)
        }
        .padding(.leading, 12).padding(.trailing, 7).padding(.vertical, 6)
        .paviCard(radius: 14)
    }

    /// Runder Knopf; klickbar, auch mit dem Gesten-Zeiger.
    private func hudButton(_ symbol: String, size: CGFloat, id: HUDHotspot.Button) -> some View {
        ZStack {
            Circle().fill(Color.white.opacity(0.10))
            Image(systemName: symbol)
                .font(.system(size: size * 0.45, weight: .bold))
                .foregroundStyle(PaviTheme.textDim)
        }
        .frame(width: size, height: size)
        .background(GeometryReader { g in
            Color.clear.preference(key: HotspotKey.self, value: [id: g.frame(in: .global)])
        })
    }

    private func debugLine(_ m: HandMetrics) -> some View {
        let r = [Finger.index, .middle, .ring, .little].map { String(format: "%.2f", m.reach[$0] ?? 0) }.joined(separator: " ")
        return Text("Reach \(r)\nPinch \(String(format: "%.2f", m.thumbIndex)) / \(String(format: "%.2f", m.thumbMiddle))  Daumen \(String(format: "%.2f", m.thumbOut))")
            .font(.system(size: 9.5, design: .monospaced))
            .foregroundStyle(PaviTheme.textDim)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var voiceCard: some View {
        VoiceContent(snap: snap, compact: false)
            .padding(14)
            .frame(width: width, alignment: .leading)
            .paviCard()
    }

    private func warning(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11)).foregroundStyle(PaviTheme.warn)
            Text(text).font(.system(size: 11.5)).foregroundStyle(PaviTheme.text)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(11)
        .frame(width: width, alignment: .leading)
        .paviCard(radius: 14)
    }
}

/// Sprachbereich (Status, Gesagtes, Antwort) – im HUD und in der Dynamic Island.
struct VoiceContent: View {
    let snap: HUDSnapshot
    let compact: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                if compact { PaviOrb(state: snap.voiceState).frame(width: 22, height: 22) }
                Text(snap.voiceState.status(name: snap.name, voiceEnabled: snap.voiceEnabled))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(PaviTheme.accentSoft)
                Spacer()
                WaveBars(active: snap.voiceState == .listening || snap.voiceState == .speaking)
                    .frame(width: 30, height: 14)
            }
            if !snap.transcript.isEmpty {
                Text("„\(snap.transcript)“").font(.system(size: 13.5, weight: .semibold)).foregroundStyle(PaviTheme.text)
                    .lineLimit(compact ? 2 : 4)
            }
            if !snap.activity.isEmpty {
                Text(snap.activity).font(.system(size: 11)).foregroundStyle(PaviTheme.textDim).lineLimit(1)
            }
            if !snap.response.isEmpty && snap.voiceState != .listening {
                Text(snap.response).font(.system(size: 12.5)).foregroundStyle(PaviTheme.text.opacity(0.82))
                    .lineLimit(compact ? 3 : 8)
            }
        }
    }
}

// MARK: - Pavi-Kugel

/// Leuchtende Kugel als Pavis Zeichen. Zuhören: pulsiert, Denken: ein Lichtbogen kreist, Sprechen: atmet mit.
struct PaviOrb: View {
    let state: VoiceState
    var fixedTime: Double? = nil

    var body: some View {
        if let fixedTime {
            Canvas { ctx, size in draw(ctx, size: size, t: fixedTime) }
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: state == .off)) { tl in
                Canvas { ctx, size in draw(ctx, size: size, t: tl.date.timeIntervalSinceReferenceDate) }
            }
        }
    }

    private func draw(_ ctx: GraphicsContext, size: CGSize, t: Double) {
        let c = CGPoint(x: size.width / 2, y: size.height / 2)
        let R = min(size.width, size.height) / 2
        func circle(_ r: CGFloat) -> Path { Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)) }
        let pulse: CGFloat = switch state {
        case .off: 0
        case .waiting: 0.03 * CGFloat(sin(t * 1.8))
        case .listening: 0.08 * CGFloat(sin(t * 6.5))
        case .thinking: 0.03 * CGFloat(sin(t * 3))
        case .speaking: 0.10 * CGFloat(abs(sin(t * 8.5)))
        }
        let core = R * (0.70 + pulse)
        var g = ctx
        if state == .off { g.opacity = 0.4 }
        // Glühen
        g.fill(circle(R), with: .radialGradient(Gradient(colors: [PaviTheme.accent.opacity(0.45), PaviTheme.accent.opacity(0)]),
                                                center: c, startRadius: core * 0.6, endRadius: R))
        // Kugel mit Verlauf und Glanzlicht
        g.fill(circle(core), with: .linearGradient(Gradient(colors: [PaviTheme.accentSoft, PaviTheme.accent, PaviTheme.accentDeep]),
                                                   startPoint: CGPoint(x: c.x - core, y: c.y - core), endPoint: CGPoint(x: c.x + core, y: c.y + core)))
        g.fill(Path(ellipseIn: CGRect(x: c.x - core * 0.55, y: c.y - core * 0.75, width: core * 0.7, height: core * 0.45)),
               with: .color(.white.opacity(0.45)))
        if state == .thinking {
            var arc = Path()
            arc.addArc(center: c, radius: R * 0.93, startAngle: .radians(t * 4), endAngle: .radians(t * 4 + 1.6), clockwise: false)
            g.stroke(arc, with: .color(PaviTheme.accentSoft), style: StrokeStyle(lineWidth: max(1.5, R * 0.12), lineCap: .round))
        }
        if state == .listening {
            let f = CGFloat((t * 1.2).truncatingRemainder(dividingBy: 1))
            g.stroke(circle(core + (R - core) * f), with: .color(PaviTheme.accentSoft.opacity(Double(1 - f))), lineWidth: 1.2)
        }
    }
}

/// Kleine Pegelbalken (beim Zuhören/Sprechen bewegt).
struct WaveBars: View {
    let active: Bool
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20.0, paused: !active)) { tl in
            Canvas { ctx, size in
                let t = tl.date.timeIntervalSinceReferenceDate
                let n = 5
                let w = size.width / CGFloat(n * 2 - 1)
                for i in 0..<n {
                    let v = active ? 0.25 + 0.75 * abs(sin(t * 6 + Double(i) * 0.9) * sin(t * 2.1 + Double(i))) : 0.18
                    let h = max(w, size.height * CGFloat(v))
                    let rect = CGRect(x: CGFloat(i) * 2 * w, y: (size.height - h) / 2, width: w, height: h)
                    ctx.fill(Path(roundedRect: rect, cornerRadius: w / 2), with: .color(PaviTheme.accent.opacity(active ? 1 : 0.4)))
                }
            }
        }
    }
}

// MARK: - Kamera

/// Live-Kamerabild in echten Farben.
struct CameraPreview: NSViewRepresentable {
    let session: AVCaptureSession
    let mirrored: Bool

    final class PreviewView: NSView {
        let previewLayer = AVCaptureVideoPreviewLayer()
        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            previewLayer.videoGravity = .resizeAspectFill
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

/// Hand-Skelett: blaue Knochen, weiße Gelenke.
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
            ctx.stroke(bones, with: .color(accent.opacity(0.35)), style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
            ctx.stroke(bones, with: .color(accent), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))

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
                let r: CGFloat = isHot ? 5 : 2.6
                if isHot {
                    ctx.fill(Path(ellipseIn: CGRect(x: p.x - 10, y: p.y - 10, width: 20, height: 20)), with: .color(accent.opacity(0.4)))
                }
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)), with: .color(.white))
            }
        }
    }
}
