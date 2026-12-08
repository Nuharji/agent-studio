import AppKit
import ApplicationServices
import AVFoundation
import Carbon
import Speech

/// Status und Abfrage aller nötigen Berechtigungen.
final class Permissions: ObservableObject {
    @Published private(set) var camera = false
    @Published private(set) var microphone = false
    @Published private(set) var speech = false
    @Published private(set) var accessibility = false
    /// Optional: nur für „Was steht hier?“.
    @Published private(set) var screen = false

    var allGranted: Bool { camera && microphone && speech && accessibility }
    var voiceReady: Bool { microphone && speech }

    func refresh() {
        camera = AVCaptureDevice.authorizationStatus(for: .video) == .authorized
        microphone = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        speech = SFSpeechRecognizer.authorizationStatus() == .authorized
        accessibility = AXIsProcessTrusted()
        screen = CGPreflightScreenCaptureAccess()
    }

    /// Fragt alle noch nicht entschiedenen Berechtigungen nacheinander ab.
    func requestAll(completion: @escaping () -> Void) {
        requestCamera {
            self.requestMicrophone {
                self.requestSpeech {
                    if !AXIsProcessTrusted() { self.promptAccessibility() }
                    self.refresh()
                    completion()
                }
            }
        }
    }

    func requestCamera(_ done: @escaping () -> Void) {
        guard AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined else { done(); return }
        AVCaptureDevice.requestAccess(for: .video) { _ in DispatchQueue.main.async { self.refresh(); done() } }
    }

    func requestMicrophone(_ done: @escaping () -> Void) {
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined else { done(); return }
        AVCaptureDevice.requestAccess(for: .audio) { _ in DispatchQueue.main.async { self.refresh(); done() } }
    }

    func requestSpeech(_ done: @escaping () -> Void) {
        guard SFSpeechRecognizer.authorizationStatus() == .notDetermined else { done(); return }
        SFSpeechRecognizer.requestAuthorization { _ in DispatchQueue.main.async { self.refresh(); done() } }
    }

    func promptAccessibility() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    enum Pane: String {
        case camera = "Privacy_Camera"
        case microphone = "Privacy_Microphone"
        case speech = "Privacy_SpeechRecognition"
        case accessibility = "Privacy_Accessibility"
        case screen = "Privacy_ScreenCapture"
    }

    static func open(_ pane: Pane) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane.rawValue)") {
            NSWorkspace.shared.open(url)
        }
    }
}

/// Globale Tastenkürzel über Carbon (funktioniert ohne Bedienungshilfen-Berechtigung).
final class HotKeys {
    static let shared = HotKeys()
    private var handlers: [UInt32: () -> Void] = [:]
    private var refs: [EventHotKeyRef] = []
    private var installed = false

    /// - Parameters: keyCode z. B. kVK_Space, modifiers z. B. controlKey | optionKey
    func register(keyCode: Int, modifiers: Int, _ handler: @escaping () -> Void) {
        installIfNeeded()
        let id = UInt32(handlers.count + 1)
        handlers[id] = handler
        var ref: EventHotKeyRef?
        let hkID = EventHotKeyID(signature: OSType(0x5041_5649), id: id) // "PAVI"
        if RegisterEventHotKey(UInt32(keyCode), UInt32(modifiers), hkID, GetApplicationEventTarget(), 0, &ref) == noErr, let ref {
            refs.append(ref)
        }
    }

    private func installIfNeeded() {
        guard !installed else { return }
        installed = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var hk = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
            let id = hk.id
            DispatchQueue.main.async { HotKeys.shared.handlers[id]?() }
            return noErr
        }, 1, &spec, nil, nil)
    }
}
