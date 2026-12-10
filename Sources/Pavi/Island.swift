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
    static let size = NSSize(width: 440, height: 260)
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
        IslandBody(snap: HUDSnapshot.live(gestures: gestures, voice: voice, settings: settings, timers: timers, plugins: plugins),
                   geometry: model.geometry, toast: model.toast)
    }
}

/// Die Island selbst – schwarz wie der Notch, wächst je nach Zustand.
struct IslandBody: View {
    let snap: HUDSnapshot
    let geometry: IslandGeometry
    let toast: IslandToast?

    enum Mode: Equatable { case hidden, compact, toast, expanded }

    var mode: Mode {
        switch snap.voiceState {
        case .listening, .thinking, .speaking: return .expanded
        default: break
        }
        if toast != nil { return .toast }
        if !snap.timers.isEmpty { return .compact }
        return .hidden
    }

    private let ear: CGFloat = 9
    private var topRow: CGFloat { geometry.notchHeight }

    private var width: CGFloat {
        switch mode {
        // Echter Notch: „Ohren“ liegen im Notch → unsichtbar. Künstlicher: Ohren sichtbar, wie aus dem Rand gewachsen.
        case .hidden: return geometry.artificial ? geometry.notchWidth + 2 * ear : geometry.notchWidth
        case .compact: return max(geometry.notchWidth, 60) + 2 * 78 + 2 * ear
        case .toast: return max(geometry.notchWidth + 2 * 70, 300) + 2 * ear
        case .expanded: return 400
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            content
                .frame(width: width, alignment: .top)
                .background(shape.fill(Color.black))
                .clipShape(shape)
                .shadow(color: .black.opacity(mode == .hidden ? 0 : 0.35), radius: 16, y: 6)
            Spacer(minLength: 0)
        }
        .frame(width: IslandPanel.size.width, height: IslandPanel.size.height, alignment: .top)
        .animation(.spring(response: 0.42, dampingFraction: 0.78), value: mode)
        .animation(.spring(response: 0.42, dampingFraction: 0.85), value: snap.response.count / 40)
        .animation(.spring(response: 0.42, dampingFraction: 0.85), value: snap.transcript.isEmpty)
    }

    private var shape: IslandShape { IslandShape(ear: ear, radius: 22) }

    @ViewBuilder private var content: some View {
        switch mode {
        case .hidden:
            Color.clear.frame(height: geometry.notchHeight)
        case .compact:
            HStack(spacing: 6) {
                if let t = snap.timers.first {
                    Image(systemName: t.paused ? "pause.fill" : (t.isAlarm ? "alarm.fill" : "timer"))
                        .font(.system(size: 12, weight: .semibold)).foregroundStyle(PaviTheme.accent)
                    Text(t.label).font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                    Spacer(minLength: geometry.notchWidth)
                    Text(t.time).font(.system(size: 13, weight: .semibold).monospacedDigit())
                        .foregroundStyle(t.paused ? .white.opacity(0.5) : PaviTheme.accentSoft)
                    if snap.timers.count > 1 {
                        Text("+\(snap.timers.count - 1)").font(.system(size: 10, weight: .semibold)).foregroundStyle(.white.opacity(0.5))
                    }
                }
            }
            .frame(height: topRow)
            .padding(.horizontal, ear + 12)
            .transition(.opacity)
        case .toast:
            VStack(spacing: 0) {
                HStack {
                    PaviOrb(state: .waiting).frame(width: 18, height: 18)
                    Spacer()
                }
                .frame(height: topRow)
                if let toast {
                    HStack(spacing: 8) {
                        Image(systemName: toast.symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(PaviTheme.accent)
                        Text(toast.text).font(.system(size: 13, weight: .medium)).foregroundStyle(.white).lineLimit(1)
                    }
                    .padding(.bottom, 12)
                    .padding(.top, 2)
                }
            }
            .padding(.horizontal, ear + 14)
            .transition(.opacity)
        case .expanded:
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    PaviOrb(state: snap.voiceState).frame(width: 22, height: 22)
                    Spacer()
                    if let t = snap.timers.first {
                        Text(t.time).font(.system(size: 11, weight: .semibold).monospacedDigit()).foregroundStyle(.white.opacity(0.6))
                    }
                    WaveBars(active: snap.voiceState == .listening || snap.voiceState == .speaking)
                        .frame(width: 26, height: 12)
                }
                .frame(height: topRow)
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
                }
                .padding(.top, 4)
                .padding(.bottom, 14)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, ear + 16)
            .transition(.opacity)
        }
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
