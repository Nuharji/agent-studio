import AVFoundation
import PaviCore
import QuartzCore
import Vision

/// Kamera + Vision: liefert pro Kamerabild die Steuerhand (oder nil) und alle erkannten Hände.
final class HandTracker: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    let session = AVCaptureSession()
    let queue = DispatchQueue(label: "pavi.camera", qos: .userInteractive)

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
                if !session.isRunning { session.startRunning() }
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
        if session.canSetSessionPreset(.vga640x480) {
            session.sessionPreset = .vga640x480
        } else if session.canSetSessionPreset(.medium) {
            session.sessionPreset = .medium
        }
        let input = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(input) else { throw TrackerError.cannotAdd }
        session.addInput(input)

        let output = AVCaptureVideoDataOutput()
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)
        guard session.canAddOutput(output) else { throw TrackerError.cannotAdd }
        session.addOutput(output)
        configured = true
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let t = CACurrentMediaTime()
        let width = CGFloat(CVPixelBufferGetWidth(pixelBuffer))
        let height = CGFloat(CVPixelBufferGetHeight(pixelBuffer))

        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up, options: [:])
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
            for (vnName, joint) in Self.jointMap {
                guard let p = recognized[vnName], p.confidence > 0.1 else { continue }
                // Vision: Ursprung unten links. Nutzer-Sicht: Ursprung oben links, ggf. gespiegelt.
                let x = mirror ? 1 - p.location.x : p.location.x
                points[joint] = CGPoint(x: x, y: 1 - p.location.y)
            }
            return HandFrame(points: points, aspect: aspect)
        }
        // Steuerhand: die, die der bisherigen am nächsten ist.
        var primary = hands.first
        if hands.count > 1, let last = lastPrimary {
            primary = hands.min { Self.palmDistance($0, last) < Self.palmDistance($1, last) }
        }
        lastPrimary = primary.flatMap(Self.palm)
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
