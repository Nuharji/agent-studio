import AppKit
import AVFoundation
import PaviCore
import SwiftUI

/// Eingabefeld für ein neues Schlüsselwort (ersetzt @State).
final class KeywordDraft: ObservableObject {
    @Published var text = ""
}

/// Ersetzt @State (dessen Makro-Plugin den Command Line Tools fehlt).
final class ClaudeLocator: ObservableObject {
    @Published var found: String?
    func refresh(custom: String) { found = ClaudeRunner.locate(custom: custom) }
}

struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var permissions: Permissions
    @ObservedObject var locator: ClaudeLocator
    @ObservedObject var assistant: VoiceAssistant
    @ObservedObject var draft: KeywordDraft
    var calibrate: () -> Void = {}
    var testVoice: () -> Void

    var body: some View {
        TabView {
            general.tabItem { Label("Allgemein", systemImage: "gearshape") }
            gestures.tabItem { Label("Gesten", systemImage: "hand.raised") }
            voice.tabItem { Label("Sprache", systemImage: "waveform") }
            claude.tabItem { Label("Claude Code", systemImage: "sparkles") }
        }
        .padding(16)
        .frame(width: 560, height: 520)
        .onAppear {
            permissions.refresh()
            locator.refresh(custom: settings.claudePath)
        }
    }

    // MARK: Allgemein

    private var general: some View {
        Form {
            Section("Berechtigungen") {
                permissionRow("Kamera", "für die Handerkennung", permissions.camera, .camera)
                permissionRow("Mikrofon", "für den Sprachassistenten", permissions.microphone, .microphone)
                permissionRow("Spracherkennung", "Sprache → Text (auf dem Gerät)", permissions.speech, .speech)
                permissionRow("Bedienungshilfen", "um Maus & Tastatur zu steuern", permissions.accessibility, .accessibility)
                permissionRow("Bildschirmaufnahme (optional)", "für „Hey Pavi, was steht hier?“", permissions.screen, .screen)
                HStack {
                    Button("Erneut anfragen") { permissions.requestAll {} }
                    Button("Status aktualisieren") { permissions.refresh() }
                }
            }
            Section("Ein/Aus") {
                Toggle("Gestensteuerung (⌃⌥G)", isOn: $settings.gesturesEnabled)
                Toggle("Sprachassistent hört auf „Hey Pavi“ / „Hey Claude“", isOn: $settings.voiceEnabled)
                Toggle("Kamerabild mit Hand-Skelett anzeigen", isOn: $settings.showPreview)
                Toggle("Beim Anmelden automatisch starten", isOn: $settings.launchAtLogin)
            }
            Section("Tastenkürzel") {
                LabeledContent("Sprachassistent jetzt / Sprechen stoppen", value: "⌃⌥ Leertaste")
                LabeledContent("Gestensteuerung an/aus", value: "⌃⌥ G")
            }
        }
        .formStyle(.grouped)
    }

    private func permissionRow(_ name: String, _ why: String, _ ok: Bool, _ pane: Permissions.Pane) -> some View {
        HStack {
            Image(systemName: ok ? "checkmark.circle.fill" : "xmark.circle.fill").foregroundStyle(ok ? .green : .red)
            VStack(alignment: .leading) {
                Text(name)
                Text(why).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if !ok { Button("Öffnen …") { Permissions.open(pane) } }
        }
    }

    // MARK: Gesten

    private var gestures: some View {
        Form {
            Section("Kalibrierung") {
                HStack {
                    Text(settings.isCalibrated ? "Auf deine Hand eingestellt ✓" : "Noch nicht kalibriert – Standardwerte")
                        .foregroundStyle(settings.isCalibrated ? .primary : .secondary)
                    Spacer()
                    if settings.isCalibrated { Button("Zurücksetzen") { settings.resetCalibration() } }
                    Button(settings.isCalibrated ? "Neu kalibrieren …" : "Kalibrieren …", action: calibrate)
                }
                Text("Misst deine Hand in vier Haltungen und stellt die Erkennung darauf ein. Auch per Sprache: „Hey Pavi, kalibrieren“.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("✌️✌️ Website-Geste") {
                TextField("Website (z. B. youtube.com)", text: $settings.website)
                HStack {
                    if settings.website.trimmingCharacters(in: .whitespaces).isEmpty {
                        Text("Trag eine Adresse ein, dann ist die Geste aktiv.").font(.caption).foregroundStyle(.secondary)
                    } else if let url = settings.websiteURL {
                        Text("Öffnet \(url.absoluteString)").font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text("Das ist keine gültige Web-Adresse.").font(.caption).foregroundStyle(.red)
                    }
                    Spacer()
                    Button("Testen") { if let url = settings.websiteURL { NSWorkspace.shared.open(url) } }
                        .disabled(settings.websiteURL == nil)
                }
                Text("Beide Hände zu Scheren ✌️ formen, ineinanderschieben, auseinanderziehen und wieder ineinanderschieben.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Zeiger") {
                slider("Zeigertempo", value: $settings.activeArea, in: 0.2...0.8, left: "schnell", right: "präzise")
                slider("Glättung", value: $settings.smoothing, in: 0.2...3.0, left: "ruhig", right: "direkt")
                slider("Klick-Empfindlichkeit", value: $settings.pinchThreshold, in: 0.18...0.45, left: "genau", right: "leicht")
            }
            Section("Scrollen & Wischen") {
                slider("Scrolltempo", value: $settings.scrollSpeed, in: 0.4...5, left: "langsam", right: "schnell")
                Toggle("Scrollrichtung umkehren", isOn: $settings.invertScroll)
            }
            Section("Einzelne Gesten (auch im ✋-Menü, ⌃⌥ M)") {
                ForEach(GestureFeature.allCases, id: \.self) { f in
                    Toggle(f.label, isOn: Binding(get: { settings.isGestureEnabled(f) },
                                                  set: { settings.setGesture(f, enabled: $0) }))
                }
            }
            Section("Kamera") {
                Toggle("Kamerabild wie ein Spiegel anzeigen", isOn: $settings.mirrorPreview)
                Toggle("Zeiger seitenrichtig (Hand nach rechts → Zeiger nach rechts; normal an)", isOn: $settings.mirrorCamera)
                Toggle("Messwerte und gehörten Text im HUD anzeigen (Fehlersuche)", isOn: $settings.showDebug)
            }
            Section("Gesten") {
                Text("""
                ✋ Hand bewegen → Zeiger · 👌 Daumen+Zeigefinger → Klick (2× = Doppelklick, halten+bewegen = Ziehen) · \
                Daumen+Mittelfinger → Rechtsklick · ✌️ Zwei Finger bewegen → Scrollen · ✊ Faust → Zeiger anhalten · \
                🖐 schnell links/rechts wischen → Schreibtisch wechseln, nach oben → Mission Control · 🤙 halten → Sprachassistent · \
                👆 „L“ (Daumen abgespreizt, Zeigefinger gestreckt): Abstand vergrößern → hineinzoomen (⌘+), verkleinern → herauszoomen (⌘−)
                """).font(.callout).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private func slider(_ title: String, value: Binding<Double>, in range: ClosedRange<Double>, left: String, right: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            HStack {
                Text(left).font(.caption).foregroundStyle(.secondary)
                Slider(value: value, in: range)
                Text(right).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Sprache

    private var voice: some View {
        Form {
            Section("Ansprache") {
                TextField("Dein Name (so spricht Pavi dich an)", text: $settings.userName)
            }
            Section("Schlüsselwörter – darauf hört Pavi") {
                Toggle("„Pavi“ (auch „Hey Pavi“)", isOn: $settings.wakePavi)
                Toggle("„Hey Claude“", isOn: $settings.wakeClaude)
                ForEach(settings.wakeKeywords, id: \.self) { k in
                    HStack {
                        Text("„\(k)“")
                        Spacer()
                        Button {
                            settings.wakeKeywords.removeAll { $0 == k }
                        } label: {
                            Image(systemName: "minus.circle.fill").foregroundStyle(.red)
                        }
                        .buttonStyle(.plain)
                        .help("Entfernen")
                    }
                }
                HStack {
                    TextField("Neues Schlüsselwort, z. B. Jarvis", text: $draft.text)
                        .onSubmit(addKeyword)
                    Button("Hinzufügen", action: addKeyword)
                        .disabled(draft.text.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                Toggle("Eigene Schlüsselwörter nur mit „Hey“, „Hallo“ oder „Okay“ davor", isOn: $settings.keywordsNeedGreeting)
                Text(settings.keywordsNeedGreeting
                     ? "Sicherer bei Alltagswörtern wie „Computer“: nur „Hey Computer, …“ weckt Pavi."
                     : "Das Schlüsselwort allein reicht, z. B. „Jarvis, wie spät ist es?“. Gut für ungewöhnliche Namen.")
                    .font(.caption).foregroundStyle(.secondary)
                if settings.wakeMatcher.isEmpty {
                    Text("⚠️ Kein Schlüsselwort aktiv – Pavi hört dann nur auf die 🤙-Geste und ⌃⌥ Leertaste.")
                        .font(.caption).foregroundStyle(.orange)
                }
                keywordTest
            }
            Section("Aktivierung") {
                slider("Pause bis Kommando-Ende", value: $settings.silenceTimeout, in: 0.8...3.0, left: "kurz", right: "lang")
                Text("Außer mit Schlüsselwörtern auch mit der 🤙-Geste oder ⌃⌥ Leertaste.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Unterbrechen: während Pavi spricht auf „Stopp“ und „Hey Pavi …“ hören", isOn: $settings.bargeIn)
                Text("Am besten mit Kopfhörern – über Lautsprecher hört das Mikrofon Pavi selbst mit (das eigene Echo wird herausgefiltert).")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Stimme") {
                Picker("Stimme", selection: $settings.voiceIdentifier) {
                    Text("Automatisch (beste deutsche)").tag("")
                    ForEach(Speaker.germanVoices(), id: \.identifier) { v in
                        Text("\(v.name) (\(qualityName(v.quality)))").tag(v.identifier)
                    }
                }
                slider("Sprechtempo", value: $settings.speechRate, in: 0.35...0.65, left: "langsam", right: "schnell")
                Button("Stimme testen", action: testVoice)
                if !Speaker.hasHighQualityGermanVoice {
                    Text("⚠️ Es ist nur eine einfache deutsche Stimme installiert – deshalb klingt Pavi blechern. Lade eine Premium-Stimme (z. B. „Anna (Premium)“ oder „Petra (Premium)“): Bedienungshilfen → Gesprochene Inhalte → Systemstimme → „i“ → Deutsch. Pavi nimmt sie danach automatisch.")
                        .font(.caption).foregroundStyle(.orange)
                }
                Button("Stimmen laden …") { Self.openVoiceSettings() }
            }
        }
        .formStyle(.grouped)
    }

    private func addKeyword() {
        settings.addWakeKeyword(draft.text)
        draft.text = ""
    }

    /// Live-Test: was die Erkennung gerade hört und ob ein Schlüsselwort darin erkannt wird.
    @ViewBuilder private var keywordTest: some View {
        let heard = assistant.heardWhileWaiting
        VStack(alignment: .leading, spacing: 3) {
            Text("Ausprobieren: sag dein Schlüsselwort").font(.caption.bold())
            if !settings.voiceEnabled || assistant.state == .off {
                Text("Pavi hört gerade nicht zu (Sprachassistent aus).").font(.caption).foregroundStyle(.secondary)
            } else if heard.isEmpty {
                Text("Noch nichts gehört …").font(.caption).foregroundStyle(.secondary)
            } else {
                HStack(alignment: .top) {
                    Text("Gehört: „\(heard)“").font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    Spacer()
                    if settings.wakeMatcher.command(in: heard) != nil {
                        Text("✓ erkannt").font(.caption.bold()).foregroundStyle(.green)
                    }
                }
            }
        }
    }

    static func openVoiceSettings() {
        let urls = ["x-apple.systempreferences:com.apple.Accessibility-Settings.extension?SpokenContent",
                    "x-apple.systempreferences:com.apple.preference.universalaccess?SpokenContent"]
        for s in urls {
            if let u = URL(string: s), NSWorkspace.shared.open(u) { return }
        }
    }

    private func qualityName(_ q: AVSpeechSynthesisVoiceQuality) -> String {
        switch q {
        case .premium: "Premium"
        case .enhanced: "Erweitert"
        default: "Standard"
        }
    }

    // MARK: Claude

    private var claude: some View {
        Form {
            Section("Claude Code") {
                TextField("Pfad zur claude-CLI (leer = automatisch suchen)", text: $settings.claudePath)
                if let found = locator.found {
                    Text("Verwendet: \(found)").font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                } else {
                    Text("Nicht gefunden – installiere Claude Code oder trag den Pfad ein.").font(.caption).foregroundStyle(.red)
                }
                Button("Neu suchen") { locator.refresh(custom: settings.claudePath) }
                Picker("Modell", selection: $settings.claudeModel) {
                    Text("Standard").tag("")
                    Text("Haiku (am schnellsten)").tag("haiku")
                    Text("Sonnet (schnell & klug)").tag("sonnet")
                    Text("Opus (am klügsten)").tag("opus")
                }
                TextField("Arbeitsordner", text: $settings.claudeWorkDir)
            }
            Section("Was darf Claude am Mac tun?") {
                Toggle("Volle Kontrolle – alle Werkzeuge ohne Rückfrage", isOn: $settings.claudeFullAccess)
                if settings.claudeFullAccess {
                    Text("⚠️ Claude darf dann beliebige Befehle ausführen und Dateien ändern, ohne zu fragen. Nur einschalten, wenn du das wirklich willst.")
                        .font(.caption).foregroundStyle(.orange)
                } else {
                    TextField("Erlaubte Werkzeuge", text: $settings.claudeAllowedTools, axis: .vertical)
                        .lineLimit(2...4)
                        .font(.system(.body, design: .monospaced))
                    HStack {
                        Text("Komma-getrennt, Claude-Code-Syntax, z. B. Bash(open:*).").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("Standard") { settings.claudeAllowedTools = AppSettings.defaultAllowedTools }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}
