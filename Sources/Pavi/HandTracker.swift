import AVFoundation
import PaviCore
import QuartzCore
import Vision

/// Kamera + Vision: liefert pro Kamerabild eine erkannte Hand (oder nil).
final class HandTracker: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    let session = AVCaptureSession()
    let queue = DispatchQueue(label: "pavi.camera", qos: .userInteractive)

    /// Wird auf `queue` aufgerufen.
    var onFrame: ((HandFrame?, Double) -> Void)?
    /// Nur auf `queue` lesen/schreiben.
    var mirror = true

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
            onFrame?(nil, t)
            return
        }
        guard let obs = request.results?.first, obs.confidence > 0.3,
              let recognized = try? obs.recognizedPoints(.all) else {
            onFrame?(nil, t)
            return
        }
        var points: [Joint: CGPoint] = [:]
        for (vnName, joint) in Self.jointMap {
            guard let p = recognized[vnName], p.confidence > 0.1 else { continue }
            // Vision: Ursprung unten links. Nutzer-Sicht: Ursprung oben links, ggf. gespiegelt.
            let x = mirror ? 1 - p.location.x : p.location.x
            points[joint] = CGPoint(x: x, y: 1 - p.location.y)
        }
        onFrame?(HandFrame(points: points, aspect: width / max(height, 1)), t)
    }
}
