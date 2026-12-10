import AppKit
import Combine
import PaviCore
import SwiftUI

// MARK: - Geometrie

/// Wo die Island sitzt: am Notch (wächst aus ihm heraus) oder – ohne Notch – unter der Menüleiste.
struct IslandGeometry: Equatable {
    var hasNotch: Bool
    var notchWidth: CGFloat
    var notchHeight: CGFloat

    static let none = IslandGeometry(hasNotch: false, notchWidth: 0, notchHeight: 30)

    static func of(_ screen: NSScreen) -> IslandGeometry {
        let top = screen.safeAreaInsets.top
        guard top > 0, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea else { return .none }
        return IslandGeometry(hasNotch: true, notchWidth: screen.frame.width - left.width - right.width + 4, notchHeight: top)
    }

    /// Bildschirm mit Notch, sonst der Hauptbildschirm.
    static var screen: NSScreen? { NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main }
}

/// Kurzer Hinweis, der kurz aus der Island herausfährt (z. B. „Blender-Plugin aktiv“).
struct IslandToast: Equatable {
    var symbol: String
    var text: String
    var id = UUID()
}

final class IslandModel: ObservableObject {
    @Published var geometry = IslandGeometry.none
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
        let top = g.hasNotch ? screen.frame.maxY : screen.visibleFrame.maxY - 6
        setFrame(NSRect(x: screen.frame.midX - Self.size.width / 2, y: top - Self.size.height,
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

    private var ear: CGFloat { geometry.hasNotch ? 9 : 0 }
    private var topRow: CGFloat { geometry.hasNotch ? geometry.notchHeight : 30 }

    private var width: CGFloat {
        switch mode {
        case .hidden: return geometry.hasNotch ? geometry.notchWidth : 120   // „Ohren“ liegen im Notch → unsichtbar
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
                .overlay(shape.stroke(Color.white.opacity(geometry.hasNotch ? 0 : 0.10), lineWidth: 1))
                .clipShape(shape)
                .shadow(color: .black.opacity(mode == .hidden ? 0 : 0.35), radius: 16, y: 6)
                .opacity(mode == .hidden && !geometry.hasNotch ? 0 : 1)
            Spacer(minLength: 0)
        }
        .frame(width: IslandPanel.size.width, height: IslandPanel.size.height, alignment: .top)
        .animation(.spring(response: 0.42, dampingFraction: 0.78), value: mode)
        .animation(.spring(response: 0.42, dampingFraction: 0.85), value: snap.response.count / 40)
        .animation(.spring(response: 0.42, dampingFraction: 0.85), value: snap.transcript.isEmpty)
    }

    private var shape: IslandShape { IslandShape(ear: ear, radius: geometry.hasNotch ? 22 : 18, roundTop: !geometry.hasNotch) }

    @ViewBuilder private var content: some View {
        switch mode {
        case .hidden:
            Color.clear.frame(height: geometry.hasNotch ? geometry.notchHeight : 30)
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
                    .padding(.top, geometry.hasNotch ? 2 : 0)
                }
            }
            .padding(.horizontal, ear + 14)
            .transition(.opacity)
        case .expanded:
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    PaviOrb(state: snap.voiceState).frame(width: 22, height: 22)
                    if !geometry.hasNotch {
                        Text(snap.voiceState.status(name: snap.name, voiceEnabled: snap.voiceEnabled))
                            .font(.system(size: 12, weight: .semibold)).foregroundStyle(PaviTheme.accentSoft)
                    }
                    Spacer()
                    if let t = snap.timers.first {
                        Text(t.time).font(.system(size: 11, weight: .semibold).monospacedDigit()).foregroundStyle(.white.opacity(0.6))
                    }
                    WaveBars(active: snap.voiceState == .listening || snap.voiceState == .speaking)
                        .frame(width: 26, height: 12)
                }
                .frame(height: topRow)
                VStack(alignment: .leading, spacing: 5) {
                    if geometry.hasNotch {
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
    var roundTop: Bool

    func path(in rect: CGRect) -> Path {
        if roundTop { return Path(roundedRect: rect, cornerRadius: min(radius, rect.height / 2), style: .continuous) }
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
