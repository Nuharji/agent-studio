import AppKit
import AVFoundation
import PaviCore
import SwiftUI

/// Text eines Eingabefelds (ersetzt @State).
final class TextDraft: ObservableObject {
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
    @ObservedObject var draft: TextDraft
    @ObservedObject var memory: MemoryStore
    @ObservedObject var memoryDraft: TextDraft
    /// Damit die Siri-Stimmen in der Auswahl erscheinen, sobald der Helfer sie gemeldet hat.
    @ObservedObject var neural = NeuralVoices.shared
    @ObservedObject var plugins = PluginManager.shared
    var calibrate: () -> Void = {}
    var testVoice: () -> Void

    var body: some View {
        TabView {
            general.tabItem { Label("Allgemein", systemImage: "gearshape") }
            gestures.tabItem { Label("Gesten", systemImage: "hand.raised") }
            voice.tabItem { Label("Sprache", systemImage: "waveform") }
            routines.tabItem { Label("Routinen", systemImage: "sunrise") }
            memoryTab.tabItem { Label("Gedächtnis", systemImage: "brain") }
            claude.tabItem { Label("Claude Code", systemImage: "sparkles") }
            pluginsTab.tabItem { Label("Plugins", systemImage: "puzzlepiece.extension") }
        }
        .padding(16)
        .frame(width: 620, height: 560)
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
                Toggle("Anzeige einblenden (⌃⌥ A)", isOn: $settings.hudVisible)
                Toggle("Alles im Notch (Dynamic Island) statt HUD oben rechts", isOn: $settings.showIsland)
                Toggle("Kamerabild mit Hand-Skelett anzeigen", isOn: $settings.showPreview)
                Toggle("Beim Anmelden automatisch starten", isOn: $settings.launchAtLogin)
            }
            Section("Tastenkürzel") {
                LabeledContent("Sprachassistent jetzt / Sprechen stoppen", value: "⌃⌥ Leertaste")
                LabeledContent("Gestensteuerung an/aus", value: "⌃⌥ G")
                LabeledContent("HUD aus-/einblenden", value: "⌃⌥ A")
                LabeledContent("Kamerabild minimieren", value: "⌃⌥ K")
                LabeledContent("Verlauf", value: "⌃⌥ H")
                LabeledContent("Mini-Menü", value: "⌃⌥ M")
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
                Toggle("Rückfragen ohne Weckwort: nach einer Antwort kurz weiter zuhören", isOn: $settings.followUp)
                if settings.followUp {
                    slider("So lange zuhören (\(Int(settings.followUpSeconds)) s)", value: $settings.followUpSeconds, in: 3...12,
                           left: "kurz", right: "lang")
                    Text("Sag „Danke“ oder „Nein, das war’s“, wenn du nichts mehr brauchst.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Toggle("Unterbrechen: während Pavi spricht auf „Stopp“ und „Hey Pavi …“ hören", isOn: $settings.bargeIn)
                Text("Am besten mit Kopfhörern – über Lautsprecher hört das Mikrofon Pavi selbst mit (das eigene Echo wird herausgefiltert).")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Musik") {
                Picker("„Spiele …“ ohne Dienst", selection: $settings.musicService) {
                    ForEach(MusicService.allCases, id: \.rawValue) { Text($0.label).tag($0.rawValue) }
                    Text("Claude entscheiden lassen").tag("")
                }
                Text("„Spiele California Gurls“ sucht den Titel, öffnet ihn und startet die Wiedergabe – blockiert der Browser das automatische Abspielen, drückt Pavi Play. „Pause“, „spiel weiter“, „nächstes Lied“ steuern jede Wiedergabe über die Medientasten.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Stimme") {
                Picker("Stimme", selection: $settings.voiceIdentifier) {
                    Text("Automatisch (beste deutsche)").tag("")
                    ForEach(Speaker.voiceOptions()) { v in
                        Text(v.name).tag(v.id)
                    }
                }
                slider("Sprechtempo", value: $settings.speechRate, in: 0.35...0.65, left: "langsam", right: "schnell")
                slider("Tonhöhe", value: $settings.speechPitch, in: 0.85...1.25, left: "tiefer", right: "höher")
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

    // MARK: Routinen

    private var routines: some View {
        Form {
            Section {
                Text("Sag einen Auslöser (z. B. „Guten Morgen“), und Pavi gibt die Anweisungen an Claude weiter. Claude kann dabei Apps öffnen, Kalender und Erinnerungen lesen, Musik starten usw. – je nachdem, was unter *Claude Code* erlaubt ist.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            ForEach($settings.routines) { $routine in
                Section {
                    HStack {
                        Toggle("", isOn: $routine.enabled).labelsHidden()
                        TextField("Name", text: $routine.name).font(.headline)
                        Button(role: .destructive) {
                            settings.routines.removeAll { $0.id == routine.id }
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                        .help("Routine löschen")
                    }
                    TextField("Auslöser (mit Komma getrennt)", text: $routine.triggers)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Anweisungen an Claude").font(.caption).foregroundStyle(.secondary)
                        TextEditor(text: $routine.instructions)
                            .font(.body)
                            .frame(minHeight: 56)
                    }
                }
            }
            Section {
                HStack {
                    Button("Neue Routine") {
                        settings.routines.append(Routine(name: "Neue Routine", triggers: "", instructions: ""))
                    }
                    Spacer()
                    Button("Beispiele wiederherstellen") {
                        let names = Set(settings.routines.map(\.name))
                        settings.routines += Routine.defaults.filter { !names.contains($0.name) }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: Gedächtnis

    private var memoryTab: some View {
        Form {
            Section("Was Pavi sich über dich gemerkt hat") {
                if memory.facts.isEmpty {
                    Text("Noch nichts. Sag z. B. „Hey Pavi, merk dir, dass ich in Dresden wohne.“")
                        .foregroundStyle(.secondary)
                }
                ForEach(memory.facts) { fact in
                    HStack(alignment: .firstTextBaseline) {
                        Text(fact.text)
                        Spacer()
                        Text(fact.date, style: .date).font(.caption).foregroundStyle(.secondary)
                        Button {
                            memory.remove(fact.id)
                        } label: {
                            Image(systemName: "minus.circle.fill").foregroundStyle(.red)
                        }
                        .buttonStyle(.plain)
                        .help("Vergessen")
                    }
                }
                HStack {
                    TextField("Selbst eintragen, z. B. „Ich trinke keinen Kaffee“", text: $memoryDraft.text)
                        .onSubmit(addMemory)
                    Button("Merken", action: addMemory)
                        .disabled(memoryDraft.text.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            Section("So funktioniert’s") {
                Text("„Merk dir, dass …“ speichert etwas. „Vergiss das“ löscht das zuletzt Gemerkte, „Vergiss, dass …“ eine bestimmte Notiz, „Vergiss alles über mich“ alles. Claude bekommt die Notizen bei jeder Frage mit – frag z. B. „Was weißt du über mich?“. Gespeichert wird nur auf diesem Mac.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private func addMemory() {
        memory.add(memoryDraft.text)
        memoryDraft.text = ""
    }

    // MARK: Claude

    private var pluginsTab: some View {
        Form {
            Section {
                if plugins.plugins.isEmpty {
                    Text("Keine Plugins gefunden.").foregroundStyle(.secondary)
                }
                ForEach(plugins.plugins) { p in
                    VStack(alignment: .leading, spacing: 4) {
                        Toggle(isOn: Binding(
                            get: { !plugins.disabled.contains(p.id) },
                            set: { on in if on { plugins.disabled.remove(p.id) } else { plugins.disabled.insert(p.id) } }
                        )) {
                            HStack(spacing: 6) {
                                Text(p.manifest.name).bold()
                                if plugins.activePlugin?.id == p.id {
                                    Text("aktiv").font(.caption).foregroundStyle(.blue)
                                }
                                Text(p.builtIn ? "mitgeliefert" : "eigenes").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        if let d = p.manifest.description { Text(d).font(.callout).foregroundStyle(.secondary) }
                        Text("\(p.manifest.commands.count) Sprachbefehle"
                             + (p.manifest.apps.isEmpty ? " · überall" : " · nur in \(p.manifest.apps.joined(separator: ", "))"))
                            .font(.caption).foregroundStyle(.secondary)
                        if let setup = p.manifest.setup {
                            Text(setup).font(.caption).fixedSize(horizontal: false, vertical: true)
                        }
                        Button("Im Finder zeigen") { NSWorkspace.shared.activateFileViewerSelecting([p.dir]) }
                            .controlSize(.small)
                    }
                    .padding(.vertical, 4)
                }
                ForEach(plugins.loadErrors, id: \.self) { e in
                    Label(e, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
            } header: {
                Text("Plugins")
            } footer: {
                Text("Ein Plugin ist ein Ordner mit einer plugin.json: Sprachbefehle (Tasten, Text, Shell, AppleScript, URL "
                     + "oder Code an eine Brücke in der App), Wissen für Claude, andere Gesten-Tasten und MCP-Server – "
                     + "jeweils nur, solange die App vorne ist. Eigene Plugins kommen in den Plugin-Ordner; "
                     + "eins mit derselben id ersetzt ein mitgeliefertes. Vorlage: das Blender-Plugin.")
            }
            HStack {
                Button("Plugin-Ordner öffnen") { NSWorkspace.shared.open(PluginManager.userDir) }
                Button("Neu laden") { plugins.reload() }
            }
        }
        .formStyle(.grouped)
    }

    private var claude: some View {
        Form {
            Section("KI") {
                let ai = PaviAISettings.load()
                Text(ai.wantsChatGPT
                     ? "Pavi antwortet mit ChatGPT (Codex), wenn es eingerichtet ist – sonst mit Claude Code."
                     : "Pavi antwortet mit Claude Code.")
                Text("Ändern in Agent Studio → Einstellungen → Pavi. Dort lässt sich auch ChatGPT anbinden; die Einstellung gilt auch für Pavi in den anderen Studio-Apps.")
                    .font(.caption).foregroundStyle(.secondary)
            }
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
