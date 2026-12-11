import AppKit
import Darwin
import Foundation

/// Steuerung von außen – für den Tab „Normal“ in Agent Studio.
///
/// Ein Unix-Socket unter `~/Library/Application Support/Pavi/control.sock` (nur für den eigenen Benutzer lesbar, 0600).
/// Pro Verbindung genau eine Anfrage: eine Zeile JSON (`{"cmd": "status"}`), die Antwort ist eine Zeile JSON,
/// danach schließt Pavi die Verbindung. Die Anfragen werden auf dem Haupt-Thread beantwortet.
final class ControlServer {
    typealias Handler = ([String: Any]) -> [String: Any]

    static var socketPath: String { JSONStore.folder.appendingPathComponent("control.sock").path }

    private let handler: Handler
    private var fd: Int32 = -1

    init(handler: @escaping Handler) {
        self.handler = handler
    }

    /// Startet den Server. Läuft schon ein anderes Pavi mit Server, bleibt dieses still.
    func start() {
        let path = Self.socketPath
        try? FileManager.default.createDirectory(at: JSONStore.folder, withIntermediateDirectories: true)
        if Self.isAlive(path) {
            NSLog("Pavi Steuerung: ein anderes Pavi antwortet schon auf \(path)")
            return
        }
        unlink(path)
        let s = socket(AF_UNIX, SOCK_STREAM, 0)
        guard s >= 0 else { NSLog("Pavi Steuerung: socket() fehlgeschlagen"); return }
        guard var addr = Self.address(path) else { close(s); return }
        let ok = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(s, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) == 0
            }
        }
        guard ok, listen(s, 8) == 0 else {
            NSLog("Pavi Steuerung: bind/listen fehlgeschlagen (\(errno))")
            close(s)
            return
        }
        chmod(path, 0o600)
        fd = s
        let thread = Thread { [weak self] in self?.acceptLoop(s) }
        thread.name = "Pavi Steuerung"
        thread.start()
    }

    func stop() {
        guard fd >= 0 else { return }
        close(fd)
        fd = -1
        unlink(Self.socketPath)
    }

    private func acceptLoop(_ s: Int32) {
        while true {
            let c = accept(s, nil, nil)
            if c < 0 {
                if errno == EINTR { continue }
                return   // Socket geschlossen
            }
            // Eigene Threads pro Verbindung wären hier übertrieben: Anfragen sind klein und schnell.
            serve(c)
        }
    }

    private func serve(_ c: Int32) {
        defer { close(c) }
        var timeout = timeval(tv_sec: 3, tv_usec: 0)
        setsockopt(c, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(c, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        var noSigPipe: Int32 = 1
        setsockopt(c, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

        var data = Data()
        var buf = [UInt8](repeating: 0, count: 4096)
        while data.count < 1_000_000 {
            let n = read(c, &buf, buf.count)
            if n <= 0 { break }
            data.append(buf, count: n)
            if buf[..<n].contains(10) { break }   // Zeilenende
        }
        if let nl = data.firstIndex(of: 10) { data = data[..<nl] }

        let reply: [String: Any]
        if let req = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            let handler = self.handler
            reply = DispatchQueue.main.sync { handler(req) }
        } else {
            reply = ["ok": false, "error": "Ungültige Anfrage"]
        }
        var out = (try? JSONSerialization.data(withJSONObject: reply)) ?? Data(#"{"ok":false}"#.utf8)
        out.append(10)
        out.withUnsafeBytes { raw in
            var off = 0
            while off < raw.count {
                let n = write(c, raw.baseAddress! + off, raw.count - off)
                if n <= 0 { break }
                off += n
            }
        }
    }

    private static func address(_ path: String) -> sockaddr_un? {
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        let capacity = MemoryLayout.size(ofValue: addr.sun_path)
        guard bytes.count < capacity else { NSLog("Pavi Steuerung: Pfad zu lang"); return nil }
        withUnsafeMutableBytes(of: &addr.sun_path) { dst in
            for (i, b) in bytes.enumerated() { dst[i] = b }
            dst[bytes.count] = 0
        }
        return addr
    }

    /// Antwortet unter `path` schon jemand?
    private static func isAlive(_ path: String) -> Bool {
        guard FileManager.default.fileExists(atPath: path), var addr = address(path) else { return false }
        let s = socket(AF_UNIX, SOCK_STREAM, 0)
        guard s >= 0 else { return false }
        defer { close(s) }
        return withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(s, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) == 0
            }
        }
    }
}
