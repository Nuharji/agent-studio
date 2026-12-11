import AppKit
import PaviCore

/// Speichert Codable-Daten als JSON unter ~/Library/Application Support/Pavi/.
enum JSONStore {
    static let folder: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Pavi", isDirectory: true)
    }()

    static func load<T: Decodable>(_ type: T.Type, from name: String) -> T? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(name)) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(type, from: data)
    }

    static func save<T: Encodable>(_ value: T, to name: String) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(value) else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: folder.appendingPathComponent(name), options: .atomic)
    }
}

// MARK: - Gedächtnis

struct MemoryFact: Codable, Identifiable, Equatable {
    var id = UUID()
    var text: String
    var date = Date()
}

/// Was Pavi sich über dich merken soll („merk dir, dass …“). Wird Claude bei jeder Frage mitgegeben.
final class MemoryStore: ObservableObject {
    @Published private(set) var facts: [MemoryFact] = JSONStore.load([MemoryFact].self, from: "gedaechtnis.json") ?? [] {
        didSet { JSONStore.save(facts, to: "gedaechtnis.json") }
    }

    func add(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !facts.contains(where: { $0.text.caseInsensitiveCompare(t) == .orderedSame }) else { return }
        facts.append(MemoryFact(text: t))
    }

    func remove(_ id: UUID) { facts.removeAll { $0.id == id } }

    @discardableResult
    func removeLast() -> MemoryFact? { facts.popLast() }

    /// „vergiss, dass …“ – passendste Notiz entfernen.
    @discardableResult
    func remove(matching query: String) -> MemoryFact? {
        guard let i = MemoryParser.bestMatch(query, in: facts.map(\.text)) else { return nil }
        return facts.remove(at: i)
    }

    func removeAll() { facts = [] }

    var texts: [String] { facts.map(\.text) }
}

// MARK: - Verlauf

final class HistoryStore: ObservableObject {
    static let maxEntries = 300
    /// Neueste zuerst.
    @Published private(set) var entries: [HistoryEntry] = JSONStore.load([HistoryEntry].self, from: "verlauf.json") ?? [] {
        didSet { JSONStore.save(entries, to: "verlauf.json") }
    }

    func add(question: String, answer: String) {
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        entries.insert(HistoryEntry(question: q, answer: answer.trimmingCharacters(in: .whitespacesAndNewlines)), at: 0)
        if entries.count > Self.maxEntries { entries.removeLast(entries.count - Self.maxEntries) }
    }

    func remove(_ id: UUID) { entries.removeAll { $0.id == id } }
    func clear() { entries = [] }
}

// MARK: - Timer & Wecker

struct PaviTimer: Identifiable, Equatable {
    let id = UUID()
    var label: String?
    var end: Date
    /// Ursprüngliche Dauer in Sekunden (0 bei Weckern).
    var duration: Int
    var isAlarm: Bool
    /// Gesetzt, solange der Timer pausiert ist: verbleibende Sekunden.
    var pausedRemaining: Int?

    var isPaused: Bool { pausedRemaining != nil }
}

/// Läuft lokal, ohne Claude. Meldet sich über `onFire`, wenn ein Timer abläuft.
final class TimerCenter: ObservableObject {
    @Published private(set) var timers: [PaviTimer] = []
    /// Tickt jede Sekunde, solange Timer laufen (für den Countdown im HUD).
    @Published private(set) var now = Date()
    var onFire: ((PaviTimer) -> Void)?
    private var tick: Timer?

    func add(_ timer: PaviTimer) {
        timers.append(timer)
        timers.sort { $0.end < $1.end }
        startTicking()
    }

    /// - Returns: Anzahl abgebrochener Timer
    @discardableResult
    func cancelAll() -> Int {
        let n = timers.count
        timers = []
        stopTicking()
        return n
    }

    func cancel(_ id: UUID) {
        timers.removeAll { $0.id == id }
        if timers.isEmpty { stopTicking() }
    }

    func remaining(_ t: PaviTimer) -> Int {
        t.pausedRemaining ?? max(0, Int(t.end.timeIntervalSince(now).rounded(.up)))
    }

    /// Pausiert alle laufenden Timer (Wecker laufen nach der Uhr und werden nicht pausiert).
    /// - Returns: Anzahl pausierter Timer
    @discardableResult
    func pauseAll() -> Int {
        now = Date()
        var n = 0
        for i in timers.indices where !timers[i].isAlarm && !timers[i].isPaused {
            timers[i].pausedRemaining = remaining(timers[i])
            n += 1
        }
        return n
    }

    @discardableResult
    func resumeAll() -> Int {
        now = Date()
        var n = 0
        for i in timers.indices {
            if let rest = timers[i].pausedRemaining {
                timers[i].end = now.addingTimeInterval(TimeInterval(rest))
                timers[i].pausedRemaining = nil
                n += 1
            }
        }
        timers.sort { $0.end < $1.end }
        return n
    }

    func togglePause(_ id: UUID) {
        guard let i = timers.firstIndex(where: { $0.id == id }), !timers[i].isAlarm else { return }
        now = Date()
        if let rest = timers[i].pausedRemaining {
            timers[i].end = now.addingTimeInterval(TimeInterval(rest))
            timers[i].pausedRemaining = nil
        } else {
            timers[i].pausedRemaining = remaining(timers[i])
        }
    }

    private func startTicking() {
        guard tick == nil else { return }
        now = Date()
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.step() }
        RunLoop.main.add(t, forMode: .common)
        tick = t
    }

    private func stopTicking() {
        tick?.invalidate()
        tick = nil
    }

    private func step() {
        now = Date()
        let due = timers.filter { !$0.isPaused && $0.end <= now }
        guard !due.isEmpty else { return }
        timers.removeAll { !$0.isPaused && $0.end <= now }
        if timers.isEmpty { stopTicking() }
        due.forEach { onFire?($0) }
    }
}
