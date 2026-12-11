import AppKit
import PaviCore
import SwiftUI

/// Verlauf: frühere Fragen und Antworten zum Nachlesen, Kopieren und erneut Fragen.
struct HistoryView: View {
    @ObservedObject var history: HistoryStore
    @ObservedObject var search: TextDraft
    var askAgain: (String) -> Void

    private var filtered: [HistoryEntry] {
        let q = search.text.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return history.entries }
        return history.entries.filter { $0.question.lowercased().contains(q) || $0.answer.lowercased().contains(q) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Verlauf durchsuchen", text: $search.text).textFieldStyle(.plain)
                Spacer()
                Text("\(history.entries.count) Einträge").font(.caption).foregroundStyle(.secondary)
                Button("Verlauf löschen …", action: confirmClear).disabled(history.entries.isEmpty)
            }
            .padding(12)
            Divider()
            if filtered.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "clock.arrow.circlepath").font(.largeTitle).foregroundStyle(.secondary)
                    Text(history.entries.isEmpty ? "Noch keine Fragen – sag „Hey Pavi …“" : "Nichts gefunden.")
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(filtered) { entry in
                            row(entry)
                            Divider()
                        }
                    }
                }
            }
        }
        .frame(minWidth: 520, minHeight: 420)
    }

    private func row(_ e: HistoryEntry) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(e.question).font(.headline).textSelection(.enabled)
                Spacer()
                Text(e.date, format: .dateTime.day().month().hour().minute()).font(.caption).foregroundStyle(.secondary)
            }
            if !e.answer.isEmpty {
                Text(e.answer).foregroundStyle(.secondary).textSelection(.enabled)
            }
            HStack(spacing: 12) {
                Button("Kopieren") { copy(e.answer.isEmpty ? e.question : e.answer) }
                Button("Nochmal fragen") { askAgain(e.question) }
                Spacer()
                Button {
                    history.remove(e.id)
                } label: {
                    Image(systemName: "trash")
                }
                .help("Eintrag löschen")
            }
            .buttonStyle(.borderless)
            .font(.caption)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func confirmClear() {
        let alert = NSAlert()
        alert.messageText = "Ganzen Verlauf löschen?"
        alert.informativeText = "Alle \(history.entries.count) Einträge werden entfernt. Das lässt sich nicht rückgängig machen."
        alert.addButton(withTitle: "Löschen")
        alert.addButton(withTitle: "Abbrechen")
        alert.buttons.first?.hasDestructiveAction = true
        if alert.runModal() == .alertFirstButtonReturn { history.clear() }
    }
}
