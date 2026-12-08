import AVFoundation
import PaviCore
import Speech

/// Kontinuierliche deutsche Spracherkennung vom Mikrofon.
/// Das Mikrofon läuft durchgehend; neu gestartet wird nur die Erkennung – so geht beim Neustart kein Wort verloren.
final class SpeechListener {
    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "de-DE"))
    private let audioEngine = AVAudioEngine()
    private var task: SFSpeechRecognitionTask?
    private var generation = 0

    /// Die Anfrage, an die das Mikrofon gerade Audio liefert (wird vom Audio-Thread gelesen).
    private let lock = NSLock()
    private var liveRequest: SFSpeechAudioBufferRecognitionRequest?

    /// Transkript der laufenden Erkennung (Main-Thread).
    var onText: ((String) -> Void)?
    /// Erkennung ist beendet (Fehler, Ende oder Zeitlimit); das Mikrofon läuft weiter (Main-Thread).
    var onEnded: ((Error?) -> Void)?

    var isRunning: Bool { task != nil }
    /// Wörter, die die Erkennung bevorzugen soll (Weckwörter).
    var contextualStrings: [String] = []

    enum ListenerError: LocalizedError {
        case unavailable, noMicrophone
        var errorDescription: String? {
            switch self {
            case .unavailable: "Deutsche Spracherkennung ist gerade nicht verfügbar."
            case .noMicrophone: "Kein Mikrofon verfügbar."
            }
        }
    }

    /// Startet (oder startet neu) die Erkennung mit leerem Transkript.
    func start() throws {
        guard let recognizer, recognizer.isAvailable else { throw ListenerError.unavailable }
        try startAudioIfNeeded()
        endTask()
        generation += 1
        let gen = generation

        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        req.taskHint = .dictation
        req.contextualStrings = contextualStrings
        if recognizer.supportsOnDeviceRecognition {
            req.requiresOnDeviceRecognition = true
        }
        lock.lock(); liveRequest = req; lock.unlock()

        task = recognizer.recognitionTask(with: req) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let ended = error != nil || (result?.isFinal ?? false)
            DispatchQueue.main.async {
                guard let self, gen == self.generation else { return }
                if let text { self.onText?(text) }
                if ended {
                    self.endTask()
                    self.onEnded?(error)
                }
            }
        }
    }

    private func startAudioIfNeeded() throws {
        guard !audioEngine.isRunning else { return }
        let input = audioEngine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw ListenerError.noMicrophone }
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            guard let self else { return }
            self.lock.lock()
            let req = self.liveRequest
            self.lock.unlock()
            req?.append(buffer)
        }
        audioEngine.prepare()
        do {
            try audioEngine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw error
        }
    }

    /// Beendet nur die Erkennung, das Mikrofon bleibt an.
    private func endTask() {
        generation += 1
        lock.lock()
        let req = liveRequest
        liveRequest = nil
        lock.unlock()
        task?.cancel()
        task = nil
        req?.endAudio()
    }

    /// Erkennung und Mikrofon aus.
    func stop() {
        endTask()
        if audioEngine.isRunning { audioEngine.stop() }
        audioEngine.inputNode.removeTap(onBus: 0)
    }
}

/// Sprachausgabe mit der besten installierten deutschen Stimme.
final class Speaker: NSObject, AVSpeechSynthesizerDelegate, @unchecked Sendable {
    private let synth = AVSpeechSynthesizer()
    private var pending = 0
    var rate: Float = 0.52
    var voiceIdentifier: String = ""
    /// Tonhöhe (1 = normal).
    var pitch: Float = 1.0

    /// Alles Gesagte ist fertig (Main-Thread).
    var onIdle: (() -> Void)?

    override init() {
        super.init()
        synth.delegate = self
    }

    var isSpeaking: Bool { pending > 0 }

    /// Deutsche Stimmen, die natürlichste zuerst: neuronale Siri-Stimmen > Premium > Erweitert > normale Apple-Stimmen
    /// (z. B. Anna) > die roboterhaften „Eloquence“-Stimmen (Shelley, Eddy, Grandpa …).
    /// Weibliche Stimmen leicht bevorzugt (passend zum Avatar).
    static func germanVoices() -> [AVSpeechSynthesisVoice] {
        func score(_ v: AVSpeechSynthesisVoice) -> Int {
            var s = 0
            switch v.quality {
            case .premium: s += 300
            case .enhanced: s += 200
            default: break
            }
            if isNeural(v) { s += 500 }
            if v.gender == .female { s += 5 }
            if v.identifier.contains("eloquence") { s -= 100 }
            if v.identifier.contains("siri") { s += 50 }
            if v.language == "de-DE" { s += 10 }
            return s
        }
        return AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix("de") }
            .sorted { (score($0), $1.name) > (score($1), $0.name) }
    }

    /// Apples neuronale Stimmen („Voice 3“ …) – klingen wie Siri.
    static func isNeural(_ v: AVSpeechSynthesisVoice) -> Bool { v.identifier.contains("neural") }

    /// Lesbarer Name: neuronale Stimmen heißen sonst nur „Voice 3“.
    static func displayName(_ v: AVSpeechSynthesisVoice) -> String {
        let gender = v.gender == .female ? "weiblich" : v.gender == .male ? "männlich" : nil
        if isNeural(v) { return "Siri-Stimme \(v.name.filter(\.isNumber)) (neuronal\(gender.map { ", \($0)" } ?? ""))" }
        let q = v.quality == .premium ? "Premium" : v.quality == .enhanced ? "Erweitert" : "Standard"
        return v.name.contains("(") ? v.name : "\(v.name) (\(q))"
    }

    /// Ist mindestens eine hochwertige (Erweitert/Premium) deutsche Stimme installiert?
    static var hasHighQualityGermanVoice: Bool {
        germanVoices().contains { $0.quality == .enhanced || $0.quality == .premium || isNeural($0) }
    }

    private var voice: AVSpeechSynthesisVoice? {
        if !voiceIdentifier.isEmpty, let v = AVSpeechSynthesisVoice(identifier: voiceIdentifier) { return v }
        return Self.germanVoices().first ?? AVSpeechSynthesisVoice(language: "de-DE")
    }

    func say(_ text: String) {
        // Ausschreiben (Uhrzeiten, Einheiten, Abkürzungen) und Satz für Satz sprechen:
        // kurze Pausen zwischen Sätzen klingen deutlich natürlicher als ein durchgehender Block.
        let sentences = SpeechText.sentences(SpeechText.speakable(text))
        guard !sentences.isEmpty else { return }
        let v = voice
        for (i, sentence) in sentences.enumerated() {
            let u = AVSpeechUtterance(string: sentence)
            u.voice = v
            u.rate = rate
            u.pitchMultiplier = pitch
            u.volume = 1.0
            u.prefersAssistiveTechnologySettings = false
            u.postUtteranceDelay = i == sentences.count - 1 ? 0.05 : (sentence.hasSuffix("?") ? 0.22 : 0.16)
            pending += 1
            synth.speak(u)
        }
    }

    func stop() {
        synth.stopSpeaking(at: .immediate)
        // didCancel setzt pending zurück; zur Sicherheit auch hier.
        pending = 0
    }

    private func finished() {
        DispatchQueue.main.async {
            // Nach stop() ist pending schon 0: dann kein weiteres onIdle.
            guard self.pending > 0 else { return }
            self.pending -= 1
            if self.pending == 0 { self.onIdle?() }
        }
    }

    func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) { finished() }
    func speechSynthesizer(_ s: AVSpeechSynthesizer, didCancel u: AVSpeechUtterance) { finished() }
}
