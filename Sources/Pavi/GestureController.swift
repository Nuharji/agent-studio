import AppKit
import PaviCore
import QuartzCore

/// Verbindet Kamera, Gesten-Engine und Systemeingaben und veröffentlicht den Zustand für die Oberfläche.
final class GestureController: ObservableObject {
    @Published private(set) var status: GestureStatus = .none
    @Published private(set) var points: [Joint: CGPoint] = [:]
    /// Weitere erkannte Hand (nur bei Zwei-Hand-Gesten).
    @Published private(set) var otherPoints: [Joint: CGPoint] = [:]
    /// Fortschritt der Scheren-Geste (für die Anzeige).
    @Published private(set) var scissorsStage: ScissorsDetector.Stage = .idle
    /// Zeitpunkt der letzten Auslösung (HUD zeigt kurz „Website“).
    @Published private(set) var scissorsFiredAt: Date?

    /// Scheren-Geste vollständig (Main-Thread).
    var onScissors: (() -> Void)?
    @Published private(set) var running = false
    @Published var errorMessage: String?

    let tracker = HandTracker()
    let input = SystemInput()
    private let engine = GestureEngine()
    private let scissors = ScissorsDetector()
    /// Glättet die Steuerhand und überbrückt kurze Erkennungsaussetzer (nur auf der Kamera-Queue).
    private let smoother = HandSmoother()
    /// Nur auf der Kamera-Queue.
    private var scissorsEnabled = false
    private var thresholds = PoseThresholds()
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
        tracker.onFrame = { [weak self] frame, hands, t in self?.handle(frame, hands: hands, t: t) }
    }

    /// Läuft auf der Kamera-Queue.
    private func handle(_ rawFrame: HandFrame?, hands: [HandFrame], t: Double) {
        let frame = smoother.update(rawFrame, t: t)
        let s: GestureStatus
        var fired = false
        if measureOnly {
            s = GestureStatus(handVisible: frame != nil, pose: nil, rawPose: nil, dragging: false,
                              metrics: frame.flatMap(HandMetrics.init))
        } else {
            if scissorsEnabled {
                fired = scissors.update(hands: hands, t: t, thresholds: thresholds)
            }
            if scissorsEnabled && scissors.holdsHands(at: t) {
                // Zwei-Hand-Geste läuft: Ein-Hand-Steuerung pausiert (sonst würde ✌️ scrollen).
                _ = engine.update(nil, t: t)
                var paused = GestureStatus.none
                paused.handVisible = frame != nil
                paused.metrics = frame.flatMap(HandMetrics.init)
                s = paused
            } else {
                s = engine.update(frame, t: t)
            }
        }
        let stage = scissors.stage
        if fired {
            DispatchQueue.main.async {
                self.scissorsFiredAt = Date()
                self.onScissors?()
            }
        }
        let hasHand = frame != nil
        // Oberfläche höchstens ~30× pro Sekunde aktualisieren.
        guard t - lastPublish > 1.0 / 30.0 || hasHand != lastHadHand || fired else { return }
        lastPublish = t
        lastHadHand = hasHand
        let pts = frame?.points ?? [:]
        let other = hands.count > 1 ? (hands.first { $0.points != rawFrame?.points }?.points ?? [:]) : [:]
        DispatchQueue.main.async {
            self.status = s
            self.points = pts
            self.otherPoints = other
            if self.scissorsStage != stage { self.scissorsStage = stage }
        }
    }

    func apply(_ settings: AppSettings) {
        let config = settings.gestureConfig
        let mirror = settings.mirrorCamera
        // Zwei Hände erkennen kostet Rechenzeit – nur wenn die Scheren-Geste an ist und eine Website eingetragen ist.
        let twoHands = config.allows(.website) && settings.websiteURL != nil
        tracker.queue.async {
            self.engine.config = config
            self.tracker.mirror = mirror
            self.thresholds = config.thresholds
            if self.scissorsEnabled != twoHands {
                self.scissorsEnabled = twoHands
                self.scissors.reset()
                self.tracker.maxHands = twoHands ? 2 : 1
            }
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
                self.otherPoints = [:]
                self.scissorsStage = .idle
            }
        }
    }
}
