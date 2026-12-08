import AppKit
import PaviCore
import QuartzCore

/// Verbindet Kamera, Gesten-Engine und Systemeingaben und veröffentlicht den Zustand für die Oberfläche.
final class GestureController: ObservableObject {
    @Published private(set) var status: GestureStatus = .none
    @Published private(set) var points: [Joint: CGPoint] = [:]
    @Published private(set) var running = false
    @Published var errorMessage: String?

    let tracker = HandTracker()
    let input = SystemInput()
    private let engine = GestureEngine()
    private var lastPublish = 0.0
    private var lastHadHand = false
    /// Nur auf der Kamera-Queue lesen.
    private var measureOnly = false

    /// Während der Kalibrierung: nur messen, keine Maus- oder Tastaturaktionen.
    var calibrating = false {
        didSet {
            let on = calibrating
            tracker.queue.async {
                self.measureOnly = on
                self.engine.reset()
            }
        }
    }

    init() {
        engine.sink = input
        tracker.onFrame = { [weak self] frame, t in self?.handle(frame, t: t) }
    }

    /// Läuft auf der Kamera-Queue.
    private func handle(_ frame: HandFrame?, t: Double) {
        let s: GestureStatus
        if measureOnly {
            s = GestureStatus(handVisible: frame != nil, pose: nil, rawPose: nil, dragging: false,
                              metrics: frame.flatMap(HandMetrics.init))
        } else {
            s = engine.update(frame, t: t)
        }
        let hasHand = frame != nil
        // Oberfläche höchstens ~30× pro Sekunde aktualisieren.
        guard t - lastPublish > 1.0 / 30.0 || hasHand != lastHadHand else { return }
        lastPublish = t
        lastHadHand = hasHand
        let pts = frame?.points ?? [:]
        DispatchQueue.main.async {
            self.status = s
            self.points = pts
        }
    }

    func apply(_ settings: AppSettings) {
        let config = settings.gestureConfig
        let mirror = settings.mirrorCamera
        tracker.queue.async {
            self.engine.config = config
            self.tracker.mirror = mirror
        }
    }

    func start() {
        guard !running else { return }
        running = true
        errorMessage = nil
        tracker.start { [weak self] error in
            guard let self else { return }
            if let error {
                self.errorMessage = error.localizedDescription
                self.running = false
            }
        }
    }

    func stop() {
        guard running else { return }
        running = false
        tracker.stop()
        tracker.queue.async {
            self.engine.reset()
            DispatchQueue.main.async {
                self.status = .none
                self.points = [:]
            }
        }
    }
}
