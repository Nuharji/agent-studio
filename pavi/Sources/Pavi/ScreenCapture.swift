import AppKit
import CoreGraphics
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers

/// Bildschirmfoto für Fragen wie „Was steht hier?“ (braucht die Berechtigung „Bildschirmaufnahme“).
enum ScreenCapture {
    enum CaptureError: LocalizedError {
        case noDisplay, writeFailed
        var errorDescription: String? {
            switch self {
            case .noDisplay: "Kein Bildschirm gefunden."
            case .writeFailed: "Bildschirmfoto konnte nicht gespeichert werden."
            }
        }
    }

    static var hasPermission: Bool { CGPreflightScreenCaptureAccess() }

    /// Zeigt beim ersten Mal die Systemabfrage, sonst die passende Seite der Systemeinstellungen.
    static func requestPermission() {
        if !CGRequestScreenCaptureAccess() {
            Permissions.open(.screen)
        }
    }

    static let folder: URL = {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return caches.appendingPathComponent("Pavi/screens", isDirectory: true)
    }()

    /// Fotografiert den Bildschirm, auf dem gerade der Mauszeiger ist (ohne Pavis eigene Fenster).
    /// Ergebnis auf dem Main-Thread.
    static func captureScreenUnderMouse(completion: @escaping (Result<URL, Error>) -> Void) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        let displayID = (screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
            ?? CGMainDisplayID()
        let scale = screen?.backingScaleFactor ?? 2

        Task {
            let result: Result<URL, Error>
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                guard let display = content.displays.first(where: { $0.displayID == displayID }) ?? content.displays.first else {
                    throw CaptureError.noDisplay
                }
                let own = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
                let filter = SCContentFilter(display: display, excludingApplications: own, exceptingWindows: [])
                let config = SCStreamConfiguration()
                // Scharf genug zum Lesen, aber nicht riesig (schneller für Claude).
                let maxSide = 1800.0
                var w = Double(display.width) * Double(scale)
                var h = Double(display.height) * Double(scale)
                let shrink = min(1, maxSide / max(w, h))
                w *= shrink; h *= shrink
                config.width = Int(w)
                config.height = Int(h)
                config.showsCursor = true
                let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                result = .success(try save(image))
            } catch {
                result = .failure(error)
            }
            await MainActor.run { completion(result) }
        }
    }

    private static func save(_ image: CGImage) throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        // Alte Fotos wegräumen – es zählt nur das aktuelle.
        for old in (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] {
            try? fm.removeItem(at: old)
        }
        let stamp = Int(Date().timeIntervalSince1970)
        let url = folder.appendingPathComponent("bildschirm-\(stamp).png")
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw CaptureError.writeFailed
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { throw CaptureError.writeFailed }
        return url
    }
}
