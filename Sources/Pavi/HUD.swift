import AppKit
import AVFoundation
import PaviCore
import SwiftUI

/// Schwebendes, nicht klickbares Fenster oben rechts: Kamerabild, erkannte Geste, Assistent-Status.
final class HUDPanel: NSPanel {
    init<Content: View>(rootView: Content) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 280, height: 520),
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
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func reposition() {
        guard let screen = NSScreen.main else { return }
        let v = screen.visibleFrame
        setFrameOrigin(NSPoint(x: v.maxX - frame.width - 12, y: v.maxY - frame.height - 8))
    }
}

struct HUDView: View {
    @ObservedObject var gestures: GestureController
    @ObservedObject var voice: VoiceAssistant
    @ObservedObject var settings: AppSettings

    var body: some View {
        VStack(alignment: .trailing, spacing: 8) {
            if settings.gesturesEnabled && gestures.running && settings.showPreview {
                cameraCard
            } else if settings.gesturesEnabled && gestures.running {
                gestureChip
            }
            if let err = gestures.errorMessage, settings.gesturesEnabled {
                bubble(icon: "exclamationmark.triangle.fill", title: "Gesten", text: err, tint: .orange)
            }
            if let err = voice.errorMessage, settings.voiceEnabled {
                bubble(icon: "mic.slash.fill", title: "Sprache", text: err, tint: .orange)
            }
            if settings.showDebug && voice.state == .waiting {
                bubble(icon: "ear", title: "Gehört", text: voice.heardWhileWaiting.isEmpty ? "Gehört: –" : "Gehört: „\(voice.heardWhileWaiting)“", tint: .secondary)
            }
            if showVoice {
                voiceCard
            }
            Spacer(minLength: 0)
        }
        .frame(width: 280, height: 520, alignment: .topTrailing)
        .animation(.easeOut(duration: 0.2), value: voice.state)
    }

    private var showVoice: Bool {
        voice.state != .off && voice.state != .waiting
    }

    private var cameraCard: some View {
        VStack(spacing: 0) {
            ZStack {
                CameraPreview(session: gestures.tracker.session, mirrored: settings.mirrorCamera)
                SkeletonView(points: gestures.points, pose: gestures.status.pose)
            }
            .frame(width: 256, height: 192)
            .clipped()
            HStack(spacing: 6) {
                Image(systemName: icon(for: gestures.status.pose)).foregroundStyle(gestures.status.handVisible ? .green : .secondary)
                Text(gestures.status.handVisible ? (gestures.status.pose?.label ?? "…") : "Keine Hand")
                    .font(.system(size: 12, weight: .semibold))
                if gestures.status.dragging { Text("· zieht").font(.system(size: 12)) }
                Spacer()
                if voice.state == .waiting {
                    Image(systemName: "ear").foregroundStyle(.secondary).help("Wartet auf „Hey Pavi“")
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            if settings.showDebug, let m = gestures.status.metrics {
                debugLine(m).padding(.horizontal, 10).padding(.bottom, 6)
            }
        }
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.white.opacity(0.15)))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private var gestureChip: some View {
        HStack(spacing: 6) {
            Image(systemName: icon(for: gestures.status.pose))
            Text(gestures.status.handVisible ? (gestures.status.pose?.label ?? "…") : "Keine Hand")
                .font(.system(size: 12, weight: .semibold))
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(.ultraThinMaterial, in: Capsule())
        .opacity(gestures.status.handVisible ? 1 : 0.6)
    }

    private func debugLine(_ m: HandMetrics) -> some View {
        let r = [Finger.index, .middle, .ring, .little].map { String(format: "%.2f", m.reach[$0] ?? 0) }.joined(separator: " ")
        return Text("reach \(r)\npinch \(String(format: "%.2f", m.thumbIndex)) / \(String(format: "%.2f", m.thumbMiddle))  daumen \(String(format: "%.2f", m.thumbOut))")
            .font(.system(size: 10, design: .monospaced))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var voiceCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: voiceIcon).symbolEffect(.pulse, isActive: voice.state == .listening || voice.state == .thinking)
                    .foregroundStyle(.tint)
                Text(voice.state.label).font(.system(size: 12, weight: .semibold))
                Spacer()
            }
            if !voice.transcript.isEmpty {
                Text("„\(voice.transcript)“").font(.system(size: 13)).foregroundStyle(.primary)
            }
            if !voice.activity.isEmpty {
                Text(voice.activity).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            if !voice.response.isEmpty && voice.state != .listening {
                Text(voice.response).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(8)
            }
        }
        .padding(12)
        .frame(width: 256, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.white.opacity(0.15)))
    }

    private func bubble(icon: String, title: String, text: String, tint: Color) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: icon).foregroundStyle(tint)
            Text(text).font(.system(size: 12))
        }
        .padding(10)
        .frame(width: 256, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
    }

    private var voiceIcon: String {
        switch voice.state {
        case .listening: "mic.fill"
        case .thinking: "sparkles"
        case .speaking: "speaker.wave.2.fill"
        default: "mic"
        }
    }

    private func icon(for pose: Pose?) -> String {
        switch pose {
        case .pointer?, .openPalm?: "hand.raised"
        case .pinchIndex?: "hand.tap"
        case .pinchMiddle?: "contextualmenu.and.cursorarrow"
        case .victory?: "arrow.up.arrow.down"
        case .fist?: "pause.circle"
        case .phone?: "phone"
        case nil: "hand.raised.slash"
        }
    }
}

/// Live-Kamerabild.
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

/// Hand-Skelett über dem Kamerabild.
struct SkeletonView: View {
    let points: [Joint: CGPoint]
    let pose: Pose?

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
                return CGPoint(x: p.x * size.width, y: p.y * size.height)
            }
            let color: Color = switch pose {
            case .pinchIndex?, .pinchMiddle?: .yellow
            case .victory?: .cyan
            case .fist?: .orange
            case .phone?: .pink
            default: .green
            }
            for chain in Self.chains {
                var path = Path()
                var started = false
                for j in chain {
                    guard let p = pt(j) else { started = false; continue }
                    if started { path.addLine(to: p) } else { path.move(to: p); started = true }
                }
                ctx.stroke(path, with: .color(color.opacity(0.9)), lineWidth: 2)
            }
            for j in Joint.allCases {
                guard let p = pt(j) else { continue }
                let r: CGFloat = (j == .thumbTip || j == .indexTip || j == .middleTip) ? 4 : 2.5
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)), with: .color(.white))
            }
        }
    }
}
