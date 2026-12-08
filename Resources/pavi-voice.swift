// Pavis Sprach-Helfer: spricht mit Apples neuronalen Siri-Stimmen.
// macOS zeigt diese Stimmen nur Apples eigenen Programmen – dieses Skript läuft über Apples
// Swift-Interpreter (/usr/bin/swift) und sieht sie deshalb. Pavi startet es im Hintergrund.
//
// Protokoll (eine JSON-Zeile pro Befehl auf stdin, Antworten auf stdout):
//   {"cmd":"voices"}                                   → voices [{"id":…,"name":…,"lang":…,"gender":…}]
//   {"cmd":"say","id":7,"text":"…","voice":"…","rate":0.5,"pitch":1,"delay":0.15}  → done 7
//   {"cmd":"stop"}                                     → (alle offenen Sätze melden done)
import AVFoundation
import Foundation

final class Helper: NSObject, AVSpeechSynthesizerDelegate {
    let synth = AVSpeechSynthesizer()
    var ids: [ObjectIdentifier: Int] = [:]

    override init() {
        super.init()
        synth.delegate = self
    }

    func out(_ s: String) {
        FileHandle.standardOutput.write((s + "\n").data(using: .utf8)!)
    }

    func handle(_ line: String) {
        guard let data = line.data(using: .utf8),
              let cmd = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        switch cmd["cmd"] as? String {
        case "voices":
            let list = AVSpeechSynthesisVoice.speechVoices()
                .filter { $0.identifier.contains("neural") }
                .map { v -> [String: String] in
                    ["id": v.identifier, "name": v.name, "lang": v.language,
                     "gender": v.gender == .female ? "f" : v.gender == .male ? "m" : ""]
                }
            let json = (try? JSONSerialization.data(withJSONObject: list)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
            out("voices " + json)
        case "say":
            let u = AVSpeechUtterance(string: cmd["text"] as? String ?? "")
            if let id = cmd["voice"] as? String { u.voice = AVSpeechSynthesisVoice(identifier: id) }
            u.rate = Float(cmd["rate"] as? Double ?? 0.5)
            u.pitchMultiplier = Float(cmd["pitch"] as? Double ?? 1)
            u.postUtteranceDelay = cmd["delay"] as? Double ?? 0
            u.prefersAssistiveTechnologySettings = false
            ids[ObjectIdentifier(u)] = cmd["id"] as? Int ?? 0
            synth.speak(u)
        case "stop":
            synth.stopSpeaking(at: .immediate)
        default:
            break
        }
    }

    private func finished(_ u: AVSpeechUtterance) {
        if let id = ids.removeValue(forKey: ObjectIdentifier(u)) { out("done \(id)") }
    }

    func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) { finished(u) }
    func speechSynthesizer(_ s: AVSpeechSynthesizer, didCancel u: AVSpeechUtterance) { finished(u) }
}

setvbuf(stdout, nil, _IOLBF, 0)
let helper = Helper()
Thread.detachNewThread {
    while let line = readLine() {
        DispatchQueue.main.async { helper.handle(line) }
    }
    exit(0)   // Pavi beendet → stdin zu → Helfer beendet sich auch
}
helper.out("ready")
RunLoop.main.run()
