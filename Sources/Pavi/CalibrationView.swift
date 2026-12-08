import AppKit
import Combine
import PaviCore
import ServiceManagement
import SwiftUI

/// Ablauf der Gesten-Kalibrierung: je Haltung kurz Zeit zum Einnehmen, dann messen.
final class CalibrationModel: ObservableObject {
    enum Phase: Equatable {
        case intro
        case step(CalibrationStep)
        case done
        case failed(String)
    }

    @Published private(set) var phase: Phase = .intro
    @Published private(set) var countdown = 0
    @Published private(set) var progress = 0.0
    @Published private(set) var result: CalibrationResult?

    let gestures: GestureController
    let settings: AppSettings
    /// Kalibrierung beendet oder abgebrochen (Kamera ggf. wieder ausschalten).
    var onEnd: (() -> Void)?

    static let samplesPerStep = 30
    private static let maxSampleTime: TimeInterval = 8

    private var samples: [CalibrationStep: [HandMetrics]] = [:]
    private var stepIndex = 0
    private var sampling = false
    private var sampleStart = Date()
    private var timer: Timer?
    private var subscription: AnyCancellable?

    init(gestures: GestureController, settings: AppSettings) {
        self.gestures = gestures
        self.settings = settings
    }

    var stepNumber: Int { stepIndex + 1 }

    func begin() {
        samples = [:]
        stepIndex = 0
        result = nil
        gestures.calibrating = true
        gestures.start()
        subscription = gestures.$status.sink { [weak self] s in self?.received(s) }
        runStep()
    }

    private func runStep() {
        let steps = CalibrationStep.allCases
        guard stepIndex < steps.count else { finish(); return }
        phase = .step(steps[stepIndex])
        progress = 0
        sampling = false
        countdown = 3
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] t in
            guard let self else { t.invalidate(); return }
            self.countdown -= 1
            if self.countdown <= 0 {
                t.invalidate()
                NSSound(named: "Tink")?.play()
                self.sampling = true
                self.sampleStart = Date()
                self.timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in self?.checkTimeout() }
            }
        }
    }

    private func received(_ s: GestureStatus) {
        guard sampling, case .step(let step) = phase, let m = s.metrics else { return }
        samples[step, default: []].append(m)
        let n = samples[step]?.count ?? 0
        progress = min(1, Double(n) / Double(Self.samplesPerStep))
        if n >= Self.samplesPerStep {
            sampling = false
            timer?.invalidate()
            NSSound(named: "Pop")?.play()
            stepIndex += 1
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.runStep() }
        }
    }

    private func checkTimeout() {
        guard sampling, case .step(let step) = phase else { return }
        guard Date().timeIntervalSince(sampleStart) > Self.maxSampleTime else { return }
        sampling = false
        timer?.invalidate()
        if (samples[step]?.count ?? 0) >= Calibrator.minSamples {
            stepIndex += 1
            runStep()
        } else {
            phase = .failed("Ich habe deine Hand bei „\(step.title)“ nicht gut genug gesehen. Halte sie ganz ins Bild, mit etwas Abstand zur Kamera.")
        }
    }

    private func finish() {
        timer?.invalidate()
        sampling = false
        if let r = Calibrator.calibrate(samples) {
            result = r
            phase = .done
            NSSound(named: "Glass")?.play()
        } else {
            phase = .failed("Die Messungen waren nicht eindeutig. Versuch es bitte noch einmal.")
        }
    }

    /// Wie die Hand gerade erkannt würde – mit den neuen Werten (Test nach der Kalibrierung).
    var livePose: Pose? {
        guard let m = gestures.status.metrics else { return nil }
        let t = result?.thresholds ?? settings.gestureConfig.thresholds
        return PoseClassifier.classify(m, t: t)
    }

    func save() {
        if let r = result { settings.applyCalibration(r.thresholds) }
        end()
    }

    func end() {
        timer?.invalidate()
        timer = nil
        sampling = false
        subscription = nil
        if gestures.calibrating { gestures.calibrating = false }
        phase = .intro
        onEnd?()
    }
}

struct CalibrationView: View {
    @ObservedObject var model: CalibrationModel
    @ObservedObject var gestures: GestureController
    @ObservedObject var settings: AppSettings
    var close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            camera
            content
        }
        .padding(20)
        .frame(width: 520)
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Gesten kalibrieren").font(.title2.bold())
                Text(subtitle).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            if case .step = model.phase {
                Text("\(model.stepNumber) / \(CalibrationStep.allCases.count)")
                    .font(.title3.monospacedDigit()).foregroundStyle(PaviTheme.accentDeep)
            }
        }
    }

    private var subtitle: String {
        switch model.phase {
        case .intro: "Pavi misst deine Hand und stellt die Erkennung genau darauf ein."
        case .step(let s): s.title
        case .done: "Fertig – probier die Gesten aus."
        case .failed: "Das hat nicht geklappt."
        }
    }

    private var camera: some View {
        ZStack {
            Color.black
            CameraPreview(session: gestures.tracker.session, mirrored: true)
            // Vorschau wie ein Spiegel; die Punkte entsprechend drehen.
            SkeletonView(points: gestures.points, pose: model.livePose, flipped: !settings.mirrorCamera)
            if case .step = model.phase, model.countdown > 0 {
                Text("\(model.countdown)")
                    .font(.system(size: 96, weight: .bold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.9))
                    .shadow(radius: 8)
            }
            if !gestures.status.handVisible, gestures.running {
                VStack {
                    Spacer()
                    Text("Keine Hand im Bild").font(.callout.bold()).padding(6)
                        .background(.black.opacity(0.6), in: Capsule()).foregroundStyle(.white)
                        .padding(10)
                }
            }
        }
        .frame(width: 480, height: 300)
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .intro:
            Text("Vier kurze Haltungen: offene Hand, Faust, Klick-Geste und Telefon-Geste. Jeweils 3 Sekunden Zeit zum Einnehmen, dann kurz still halten. Während der Kalibrierung steuert Pavi die Maus nicht.")
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                if settings.isCalibrated {
                    Button("Kalibrierung zurücksetzen") { settings.resetCalibration() }
                }
                Spacer()
                Button("Abbrechen", action: close)
                Button("Los geht’s") { model.begin() }.keyboardShortcut(.defaultAction)
            }
        case .step(let step):
            Text(step.instruction).font(.title3).fixedSize(horizontal: false, vertical: true)
            ProgressView(value: model.progress)
            HStack {
                Spacer()
                Button("Abbrechen") { model.end(); close() }
            }
        case .done:
            if let r = model.result {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(r.notes, id: \.self) { Text("• " + $0).font(.callout).foregroundStyle(.secondary) }
                }
            }
            HStack {
                Text("Live erkannt:")
                Text(model.livePose?.label ?? "–").bold().foregroundStyle(PaviTheme.accentDeep)
            }
            HStack {
                Spacer()
                Button("Nochmal") { model.begin() }
                Button("Abbrechen") { model.end(); close() }
                Button("Übernehmen") { model.save(); close() }.keyboardShortcut(.defaultAction)
            }
        case .failed(let message):
            Text(message).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Abbrechen") { model.end(); close() }
                Button("Nochmal") { model.begin() }.keyboardShortcut(.defaultAction)
            }
        }
    }
}

/// Pavi beim Anmelden starten (Anmeldeobjekte in den Systemeinstellungen).
enum LoginItem {
    static var status: SMAppService.Status { SMAppService.mainApp.status }
    static var isEnabled: Bool { status == .enabled }

    /// - Returns: Fehlermeldung oder nil
    @discardableResult
    static func set(_ on: Bool) -> String? {
        do {
            if on {
                if status != .enabled { try SMAppService.mainApp.register() }
            } else if status == .enabled || status == .requiresApproval {
                try SMAppService.mainApp.unregister()
            }
            return nil
        } catch {
            return error.localizedDescription
        }
    }
}
