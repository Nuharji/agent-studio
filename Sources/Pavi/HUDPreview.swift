import AppKit
import PaviCore
import SwiftUI

/// Rendert das HUD mit Beispieldaten in eine PNG-Datei (ohne Kamera/Mikrofon).
@MainActor
func renderHUDPreview(to path: String) {
    // Beispielhand (Nutzer-Sicht, normiert): Daumen und Zeigefinger fast zusammen.
    func hand(pinch: Bool) -> [Joint: CGPoint] {
        var p: [Joint: CGPoint] = [.wrist: CGPoint(x: 0.52, y: 0.92)]
        let base: [(Finger, CGFloat)] = [(.index, 0.42), (.middle, 0.50), (.ring, 0.58), (.little, 0.65)]
        for (f, x) in base {
            let len: CGFloat = f == .little ? 0.22 : (f == .middle ? 0.33 : 0.29)
            let top = 0.62 - len
            p[f.mcpJoint] = CGPoint(x: x, y: 0.62)
            p[f.pipJoint] = CGPoint(x: x - 0.01, y: 0.62 - len * 0.45)
            p[f.dipJoint] = CGPoint(x: x - 0.015, y: 0.62 - len * 0.75)
            p[f.tipJoint] = CGPoint(x: x - 0.02, y: top)
        }
        p[.thumbCMC] = CGPoint(x: 0.43, y: 0.85)
        p[.thumbMP] = CGPoint(x: 0.35, y: 0.76)
        if pinch {
            p[.indexPIP] = CGPoint(x: 0.38, y: 0.47); p[.indexDIP] = CGPoint(x: 0.33, y: 0.45); p[.indexTip] = CGPoint(x: 0.30, y: 0.50)
            p[.thumbIP] = CGPoint(x: 0.30, y: 0.66); p[.thumbTip] = CGPoint(x: 0.29, y: 0.53)
        } else {
            p[.thumbIP] = CGPoint(x: 0.29, y: 0.69); p[.thumbTip] = CGPoint(x: 0.24, y: 0.62)
        }
        return p
    }

    func snap(_ state: VoiceState, pose: Pose?, pinch: Bool, transcript: String = "", activity: String = "",
              response: String = "", errors: [String] = []) -> HUDSnapshot {
        HUDSnapshot(name: AppSettings.shared.trimmedName, voiceState: state, voiceEnabled: true, gesturesRunning: true,
                    showCamera: true, handVisible: pose != nil, pose: pose, dragging: false, points: pose == nil ? [:] : hand(pinch: pinch),
                    disabledGestures: 2, transcript: transcript, activity: activity, response: response, errors: errors,
                    heard: nil, metrics: nil)
    }

    let fakeCamera = LinearGradient(colors: [Color(white: 0.16), Color(white: 0.07)], startPoint: .top, endPoint: .bottom)
    let name = AppSettings.shared.trimmedName
    let notch = IslandGeometry(notchWidth: 190, notchHeight: 32)
    let fakeNotch = IslandGeometry(artificial: true, notchWidth: IslandGeometry.artificialWidth, notchHeight: 24)
    func island(_ s: HUDSnapshot, geometry: IslandGeometry? = nil, toast: IslandToast? = nil, hand: Bool = false,
                height: CGFloat = 150) -> some View {
        let g = geometry ?? notch
        return IslandBody(snap: s, geometry: g, toast: toast, handRecent: hand) { fakeCamera }
            .frame(height: height, alignment: .top)
            .clipped()
            .background(alignment: .top) {
                // angedeutete Menüleiste
                Color(white: 0.85).opacity(0.35).frame(height: g.notchHeight)
            }
    }
    let withTimer: HUDSnapshot = {
        var s = snap(.waiting, pose: .pointer, pinch: false)
        s.timers = [HUDTimer(id: UUID(), time: "9:42", label: "Die Wäsche", isAlarm: false)]
        return s
    }()
    let islands = VStack(alignment: .leading, spacing: 0) {
        HStack(alignment: .top, spacing: 16) {
            island(snap(.waiting, pose: nil, pinch: false), geometry: fakeNotch, height: 90)
            island(snap(.waiting, pose: nil, pinch: false), height: 90)   // echter Notch in Ruhe
            island(withTimer, height: 90)
            island({ var s = withTimer; s.showCamera = false; return s }(), hand: true, height: 90)   // Hand da, Kamerabild aus
        }
        HStack(alignment: .top, spacing: 16) {
            island(snap(.waiting, pose: .pinchIndex, pinch: true), hand: true, height: 320)
            island({
                var s = snap(.speaking, pose: nil, pinch: false, transcript: "Wie wird das Wetter morgen",
                             response: "Morgen wird es sonnig bei bis zu zwölf Grad, \(name).")
                s.plugin = "Blender"
                return s
            }(), height: 240)
            VStack(spacing: 0) {
                island(snap(.waiting, pose: nil, pinch: false), toast: IslandToast(symbol: "puzzlepiece.extension.fill", text: "Blender-Plugin aktiv"), height: 110)
                island(snap(.waiting, pose: nil, pinch: false,
                            errors: ["Bedienungshilfen-Berechtigung fehlt – Pavi kann die Maus noch nicht steuern."]), height: 120)
            }
        }
    }
    let hudRow = HStack(alignment: .top, spacing: 24) {
        HUDBody(snap: {
            var s = snap(.waiting, pose: .pointer, pinch: false)
            s.timers = [HUDTimer(id: UUID(), time: "9:42", label: "Die Wäsche", isAlarm: false),
                        HUDTimer(id: UUID(), time: "7:30", label: "Wecker", isAlarm: true)]
            return s
        }()) { fakeCamera }
        HUDBody(snap: snap(.listening, pose: .pinchIndex, pinch: true, transcript: "Wie wird das Wetter morgen")) { fakeCamera }
        HUDBody(snap: snap(.speaking, pose: nil, pinch: false, transcript: "Wie wird das Wetter morgen",
                           response: "Morgen wird es sonnig bei bis zu zwölf Grad, \(name).",
                           errors: ["Bedienungshilfen-Berechtigung fehlt – Pavi kann die Maus noch nicht steuern."])) { fakeCamera }
    }
    let views = VStack(alignment: .leading, spacing: 8) {
        islands
        hudRow
    }
    .padding(24)
    .background(LinearGradient(colors: [Color(red: 0.20, green: 0.24, blue: 0.32), Color(red: 0.42, green: 0.36, blue: 0.40)],
                               startPoint: .topLeading, endPoint: .bottomTrailing))

    let renderer = ImageRenderer(content: views)
    renderer.scale = 2
    guard let image = renderer.nsImage, let tiff = image.tiffRepresentation,
          let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else {
        print("Rendern fehlgeschlagen")
        return
    }
    try? png.write(to: URL(fileURLWithPath: path))
    print("HUD-Vorschau: \(path)")
}

private extension Finger {
    var mcpJoint: Joint { switch self { case .index: .indexMCP; case .middle: .middleMCP; case .ring: .ringMCP; case .little: .littleMCP } }
    var pipJoint: Joint { switch self { case .index: .indexPIP; case .middle: .middlePIP; case .ring: .ringPIP; case .little: .littlePIP } }
    var dipJoint: Joint { switch self { case .index: .indexDIP; case .middle: .middleDIP; case .ring: .ringDIP; case .little: .littleDIP } }
    var tipJoint: Joint { switch self { case .index: .indexTip; case .middle: .middleTip; case .ring: .ringTip; case .little: .littleTip } }
}
