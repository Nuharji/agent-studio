import AVFoundation
import CoreImage
import PaviCore
import QuartzCore
import Vision

/// Kamera + Vision: liefert pro Kamerabild die Steuerhand (oder nil) und alle erkannten Hände.
final class HandTracker: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    let session = AVCaptureSession()
    let queue = DispatchQueue(label: "pavi.camera", qos: .userInteractive)
    /// Kamerabild für die Anzeige – aus denselben Bildern, die Vision bekommt.
    let feed = CameraFeed()
    private var frameCount = 0

    /// Wird auf `queue` aufgerufen.
    var onFrame: ((HandFrame?, [HandFrame], Double) -> Void)?
    /// Nur auf `queue` lesen/schreiben.
    var mirror = true
    /// 2, wenn Zwei-Hand-Gesten an sind (kostet etwas mehr Rechenzeit). Nur auf `queue`.
    var maxHands = 1 {
        didSet { request.maximumHandCount = maxHands }
    }
    /// Handflächenmitte der zuletzt steuernden Hand – damit bei zwei Händen dieselbe Hand den Zeiger behält.
    private var lastPrimary: CGPoint?

    /// Gewünschte Kameraauflösung (Breite × Höhe); nil = automatisch die beste 4:3-Auflösung um 1280 px Breite.
    var preferredSize: (Int32, Int32)?
    /// Breite der Bilder für Vision (skaliert, Seitenverhältnis bleibt). 0 = unskaliert.
    var analysisWidth: Int = 0
    private var output: AVCaptureVideoDataOutput?
    /// Zur Messung: Dauer der letzten Handerkennung in Millisekunden und Konfidenz der Steuerhand. Nur auf `queue`.
    private(set) var lastVisionMs = 0.0
    private(set) var lastConfidence: Float = 0
    /// Verworfene Bilder (weil die Verarbeitung noch lief) und Kamera-Zeitstempel – für die Diagnose.
    private(set) var droppedFrames = 0
    private(set) var cameraTimes: [Double] = []
    /// Größe der Bilder, die tatsächlich bei Vision ankommen.
    private(set) var bufferSize = "–"
    /// Tatsächlich verwendete Auflösung und Bildrate (für die Diagnose).
    var activeFormat: String {
        guard let d = (session.inputs.first as? AVCaptureDeviceInput)?.device else { return "–" }
        let dim = CMVideoFormatDescriptionGetDimensions(d.activeFormat.formatDescription)
        let fps = d.activeVideoMinFrameDuration.seconds > 0 ? 1 / d.activeVideoMinFrameDuration.seconds : 0
        return "\(dim.width)×\(dim.height) @ \(Int(fps.rounded())) fps, Preset \(session.sessionPreset.rawValue)"
    }

    private var configured = false
    private let request: VNDetectHumanHandPoseRequest = {
        let r = VNDetectHumanHandPoseRequest()
        r.maximumHandCount = 1
        return r
    }()

    private static let jointMap: [(VNHumanHandPoseObservation.JointName, Joint)] = [
        (.wrist, .wrist),
        (.thumbCMC, .thumbCMC), (.thumbMP, .thumbMP), (.thumbIP, .thumbIP), (.thumbTip, .thumbTip),
        (.indexMCP, .indexMCP), (.indexPIP, .indexPIP), (.indexDIP, .indexDIP), (.indexTip, .indexTip),
        (.middleMCP, .middleMCP), (.middlePIP, .middlePIP), (.middleDIP, .middleDIP), (.middleTip, .middleTip),
        (.ringMCP, .ringMCP), (.ringPIP, .ringPIP), (.ringDIP, .ringDIP), (.ringTip, .ringTip),
        (.littleMCP, .littleMCP), (.littlePIP, .littlePIP), (.littleDIP, .littleDIP), (.littleTip, .littleTip),
    ]

    enum TrackerError: LocalizedError {
        case noCamera, cannotAdd
        var errorDescription: String? {
            switch self {
            case .noCamera: "Keine Kamera gefunden."
            case .cannotAdd: "Kamera konnte nicht verbunden werden (wird sie von einer anderen App benutzt?)."
            }
        }
    }

    /// Startet die Kamera. `completion` wird auf dem Main-Thread aufgerufen.
    func start(completion: @escaping (Error?) -> Void) {
        queue.async { [self] in
            do {
                if !configured { try configure() }
                if !session.isRunning {
                    session.startRunning()
                    // Erst nach dem Start setzen – sonst überschreibt die Sitzungs-Voreinstellung das Format wieder.
                    try applyFormat()
                }
                DispatchQueue.main.async { completion(nil) }
            } catch {
                DispatchQueue.main.async { completion(error) }
            }
        }
    }

    func stop() {
        queue.async { [self] in
            if session.isRunning { session.stopRunning() }
        }
    }

    private func configure() throws {
        guard let device = AVCaptureDevice.default(for: .video) else { throw TrackerError.noCamera }
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        let input = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(input) else { throw TrackerError.cannotAdd }
        session.addInput(input)
        let output = AVCaptureVideoDataOutput()
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)
        guard session.canAddOutput(output) else { throw TrackerError.cannotAdd }
        session.addOutput(output)
        self.output = output
        configured = true
    }

    /// Höhere Auflösung = genauere Fingergelenke (Vision schneidet die Hand aus dem vollen Bild aus).
    /// Feste 30 Bilder/s: bei wenig Licht würde die Kamera sonst auf 15 fallen (ruckeliger, mehr Bewegungsunschärfe).
    private func applyFormat() throws {
        guard let device = (session.inputs.first as? AVCaptureDeviceInput)?.device else { return }
        guard let format = Self.bestFormat(device, preferred: preferredSize) else { return }
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        if device.activeFormat != format { device.activeFormat = format }
        // Optional kleiner skalieren (zum Messen). Gemessen: Vision ist mit dem vollen Bild nicht langsamer.
        let dim = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
        var settings: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
        if analysisWidth > 0 && Int(dim.width) > analysisWidth {
            settings[kCVPixelBufferWidthKey as String] = analysisWidth
            settings[kCVPixelBufferHeightKey as String] = Int((Double(analysisWidth) * Double(dim.height) / Double(dim.width)).rounded())
        }
        // Ohne Größenangabe liefert die Ausgabe das volle 4:3-Bild (mit Angabe schneidet sie auf 16:9 zu).
        output?.videoSettings = settings
        let fps = min(format.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 30, 30)
        let frame = CMTime(value: 1, timescale: CMTimeScale(fps))
        device.activeVideoMinFrameDuration = frame
        device.activeVideoMaxFrameDuration = frame
    }

    func captureOutput(_ output: AVCaptureOutput, didDrop sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        droppedFrames += 1
    }

    /// Wählt das Kameraformat: am liebsten 4:3 (volle Sensorhöhe → Hand bleibt länger im Bild) mit 1000–2000 px Breite.
    static func bestFormat(_ device: AVCaptureDevice, preferred: (Int32, Int32)?) -> AVCaptureDevice.Format? {
        let formats = device.formats.filter { f in f.videoSupportedFrameRateRanges.contains { $0.maxFrameRate >= 24 } }
        func dims(_ f: AVCaptureDevice.Format) -> CMVideoDimensions { CMVideoFormatDescriptionGetDimensions(f.formatDescription) }
        if let (w, h) = preferred, let f = formats.first(where: { dims($0).width == w && dims($0).height == h }) { return f }
        func score(_ f: AVCaptureDevice.Format) -> Double {
            let d = dims(f)
            guard d.width >= d.height else { return -1 }      // kein Hochformat
            let ratio = Double(d.width) / Double(d.height)
            var s = 0.0
            if abs(ratio - 4.0 / 3.0) < 0.05 { s += 2 }        // 4:3 bevorzugt
            if (1000...2000).contains(Int(d.width)) { s += 2 }  // genau genug, aber nicht zu langsam
            s -= abs(Double(d.width) - 1500) / 2000
            if f.videoSupportedFrameRateRanges.contains(where: { $0.maxFrameRate >= 30 }) { s += 1 }
            return s
        }
        return formats.max { score($0) < score($1) }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        if cameraTimes.count < 600 { cameraTimes.append(CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds) }
        let t = CACurrentMediaTime()
        let width = CGFloat(CVPixelBufferGetWidth(pixelBuffer))
        let height = CGFloat(CVPixelBufferGetHeight(pixelBuffer))
        bufferSize = "\(Int(width))×\(Int(height))"
        frameCount &+= 1
        if frameCount % 2 == 0 { feed.push(pixelBuffer) }   // 15 Bilder/s reichen für die Anzeige

        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up, options: [:])
        let visionStart = CACurrentMediaTime()
        defer { lastVisionMs = (CACurrentMediaTime() - visionStart) * 1000 }
        do {
            try handler.perform([request])
        } catch {
            lastPrimary = nil
            onFrame?(nil, [], t)
            return
        }
        let aspect = width / max(height, 1)
        let hands: [HandFrame] = (request.results ?? []).compactMap { obs in
            guard obs.confidence > 0.3, let recognized = try? obs.recognizedPoints(.all) else { return nil }
            var points: [Joint: CGPoint] = [:]
            var confidence: [Joint: Float] = [:]
            for (vnName, joint) in Self.jointMap {
                guard let p = recognized[vnName], p.confidence > 0.1 else { continue }
                // Vision: Ursprung unten links. Nutzer-Sicht: Ursprung oben links, ggf. gespiegelt.
                let x = mirror ? 1 - p.location.x : p.location.x
                points[joint] = CGPoint(x: x, y: 1 - p.location.y)
                confidence[joint] = p.confidence
            }
            return HandFrame(points: points, aspect: aspect, confidence: confidence)
        }
        // Steuerhand: die, die der bisherigen am nächsten ist.
        var primary = hands.first
        if hands.count > 1, let last = lastPrimary {
            primary = hands.min { Self.palmDistance($0, last) < Self.palmDistance($1, last) }
        }
        lastPrimary = primary.flatMap(Self.palm)
        if let primary, let i = hands.firstIndex(where: { $0.points == primary.points }) {
            lastConfidence = request.results?.filter { $0.confidence > 0.3 }[safe: i]?.confidence ?? 0
        }
        onFrame?(primary, hands, t)
    }

    private static func palm(_ f: HandFrame) -> CGPoint? {
        let pts = [Joint.wrist, .indexMCP, .middleMCP, .littleMCP].compactMap { f[$0] }
        guard !pts.isEmpty else { return nil }
        return CGPoint(x: pts.map(\.x).reduce(0, +) / CGFloat(pts.count), y: pts.map(\.y).reduce(0, +) / CGFloat(pts.count))
    }

    private static func palmDistance(_ f: HandFrame, _ p: CGPoint) -> CGFloat {
        guard let q = palm(f) else { return .infinity }
        return hypot(q.x - p.x, q.y - p.y)
    }
}

private extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

/// Liefert das Kamerabild an die Anzeige (Island, HUD, Kalibrierung).
/// Bewusst ohne eigene AVCaptureVideoPreviewLayer: Jede neue Vorschau-Ebene baut die Kamera-Sitzung neu auf –
/// die Kamera stockt, setzt ihr Format zurück und lieferte danach zum Teil gar keine Bilder mehr an Vision.
final class CameraFeed: ObservableObject {
    @Published private(set) var image: CGImage?
    private let lock = NSLock()
    private var viewers = 0
    private var pending = false
    private let context = CIContext(options: [.cacheIntermediates: false])
    /// Breite des Anzeigebilds in Pixeln.
    private let width: CGFloat = 520

    /// Auf dem Main-Thread: eine Ansicht zeigt das Bild bzw. nicht mehr.
    func attach() { lock.withLock { viewers += 1 } }
    func detach() {
        let none = lock.withLock { viewers = max(0, viewers - 1); return viewers == 0 }
        if none { image = nil }
    }

    /// Auf der Kamera-Queue.
    func push(_ buffer: CVPixelBuffer) {
        let go = lock.withLock { () -> Bool in
            guard viewers > 0, !pending else { return false }
            pending = true
            return true
        }
        guard go else { return }
        let ci = CIImage(cvPixelBuffer: buffer)
        let scale = min(1, width / max(ci.extent.width, 1))
        let cg = context.createCGImage(ci.transformed(by: CGAffineTransform(scaleX: scale, y: scale)),
                                       from: CGRect(x: 0, y: 0, width: (ci.extent.width * scale).rounded(),
                                                    height: (ci.extent.height * scale).rounded()))
        DispatchQueue.main.async {
            self.lock.withLock { self.pending = false }
            if let cg, self.lock.withLock({ self.viewers > 0 }) { self.image = cg }
        }
    }
}
