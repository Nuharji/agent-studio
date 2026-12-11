import AppKit
import Carbon
import Combine
import PaviCore
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    let settings = AppSettings.shared
    let permissions = Permissions()
    lazy var gestures = GestureController()
    lazy var voice = VoiceAssistant(settings: settings)

    private var statusItem: NSStatusItem!
    private var hud: HUDPanel!
    private var island: IslandPanel!
    private lazy var islandModel = IslandModel()
    private lazy var plugins = PluginManager.shared
    private var lastToastPlugin: String?
    private var settingsWindow: NSWindow?
    private var calibrationWindow: NSWindow?
    private var historyWindow: NSWindow?
    private lazy var calibration = CalibrationModel(gestures: gestures, settings: settings)
    /// Zuletzt an macOS übergebener Autostart-Wunsch.
    private var appliedLoginItem: Bool?
    private var cancellables = Set<AnyCancellable>()
    /// Steuerung durch Agent Studio (Tab „Normal“), siehe ControlServer.swift.
    private var control: ControlServer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupStatusItem()
        _ = NeuralVoices.shared   // Sprach-Helfer für die Siri-Stimmen früh starten (braucht ~1 s)

        let hotspot = HUDHotspot()
        hotspot.onToggle = { [weak self] in self?.settings.showPreview.toggle() }
        hotspot.onHide = { [weak self] in
            NSSound(named: "Pop")?.play()
            self?.settings.hudVisible = false
        }
        hud = HUDPanel(rootView: HUDView(gestures: gestures, voice: voice, settings: settings, timers: voice.timers,
                                         plugins: plugins, hotspot: hotspot), hotspot: hotspot)
        island = IslandPanel(rootView: IslandView(gestures: gestures, voice: voice, settings: settings, timers: voice.timers,
                                                  plugins: plugins, model: islandModel), model: islandModel)
        // Kurzer Hinweis in der Island, wenn eine App mit Plugin nach vorne kommt.
        plugins.$frontmost
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self, let p = self.plugins.activePlugin, p.id != self.lastToastPlugin else {
                    if self?.plugins.activePlugin == nil { self?.lastToastPlugin = nil }
                    return
                }
                self.lastToastPlugin = p.id
                self.islandModel.show("puzzlepiece.extension.fill", "\(p.name)-Plugin aktiv")
            }
            .store(in: &cancellables)

        gestures.input.onVoice = { [weak self] in
            DispatchQueue.main.async { self?.voice.activate() }
        }
        voice.onGestures = { [weak self] on in self?.settings.gesturesEnabled = on }
        voice.onVoiceEnabled = { [weak self] on in self?.settings.voiceEnabled = on }
        voice.onPreview = { [weak self] on in self?.settings.showPreview = on }
        voice.onHUD = { [weak self] on in self?.settings.hudVisible = on }
        voice.onCalibrate = { [weak self] in self?.showCalibration() }
        gestures.onScissors = { [weak self] in self?.openWebsite() }
        calibration.onEnd = { [weak self] in self?.apply() }

        // Einstellungen live übernehmen.
        settings.objectWillChange
            .debounce(for: .milliseconds(150), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.apply() }
            .store(in: &cancellables)
        voice.$state.sink { [weak self] _ in DispatchQueue.main.async { self?.updateIcon() } }.store(in: &cancellables)
        gestures.$running.sink { [weak self] _ in DispatchQueue.main.async { self?.updateIcon() } }.store(in: &cancellables)

        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            self?.hud.reposition()
            self?.island.reposition()
            self?.apply()
        }

        HotKeys.shared.register(keyCode: kVK_Space, modifiers: controlKey | optionKey) { [weak self] in self?.voice.activate() }
        HotKeys.shared.register(keyCode: kVK_ANSI_G, modifiers: controlKey | optionKey) { [weak self] in
            guard let self else { return }
            self.settings.gesturesEnabled.toggle()
        }
        // Kamerabild minimieren / aufklappen.
        HotKeys.shared.register(keyCode: kVK_ANSI_K, modifiers: controlKey | optionKey) { [weak self] in
            self?.settings.showPreview.toggle()
        }
        // HUD komplett aus-/einblenden.
        HotKeys.shared.register(keyCode: kVK_ANSI_A, modifiers: controlKey | optionKey) { [weak self] in
            self?.settings.hudVisible.toggle()
        }
        HotKeys.shared.register(keyCode: kVK_ANSI_H, modifiers: controlKey | optionKey) { [weak self] in
            self?.showHistory()
        }
        // Mini-Menü während der Benutzung öffnen.
        HotKeys.shared.register(keyCode: kVK_ANSI_M, modifiers: controlKey | optionKey) { [weak self] in
            self?.statusItem.button?.performClick(nil)
        }

        control = ControlServer { [weak self] req in self?.handleControl(req) ?? ["ok": false] }
        control?.start()

        permissions.refresh()
        permissions.requestAll { [weak self] in
            guard let self else { return }
            self.apply()
            if !self.permissions.allGranted { self.showSettings() }
        }
        // Bedienungshilfen werden oft erst später erlaubt → regelmäßig nachsehen.
        Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            guard let self else { return }
            let before = (self.permissions.accessibility, self.permissions.camera, self.permissions.voiceReady)
            self.permissions.refresh()
            if before != (self.permissions.accessibility, self.permissions.camera, self.permissions.voiceReady) {
                self.apply()
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        control?.stop()
        gestures.stop()
        voice.stopEverything()
    }

    /// Einstellungen + Berechtigungen → laufende Dienste.
    private func apply() {
        gestures.apply(settings)
        if gestures.calibrating {
            // Kalibrierung braucht die Kamera, unabhängig vom Schalter.
        } else if settings.gesturesEnabled && permissions.camera {
            gestures.start()
            gestures.errorMessage = permissions.accessibility ? nil
                : "Bedienungshilfen-Berechtigung fehlt – Pavi kann die Maus noch nicht steuern."
        } else {
            gestures.stop()
            gestures.errorMessage = settings.gesturesEnabled && !permissions.camera ? "Kamera-Berechtigung fehlt." : nil
        }
        voice.configure(wakeEnabled: settings.voiceEnabled, authorized: permissions.voiceReady)
        // Anzeige an (⌃⌥ A): alles in der Island am Notch – oder, wenn die Island aus ist, im HUD oben rechts.
        let showIsland = settings.hudVisible && settings.showIsland
        let showHUD = settings.hudVisible && !settings.showIsland
        if showIsland != island.isVisible {
            if showIsland { island.reposition(); island.orderFrontRegardless() } else { island.orderOut(nil) }
        }
        if showHUD != hud.isVisible {
            if showHUD { hud.reposition(); hud.orderFrontRegardless() } else { hud.orderOut(nil) }
        }
        if appliedLoginItem != settings.launchAtLogin {
            appliedLoginItem = settings.launchAtLogin
            if let error = LoginItem.set(settings.launchAtLogin) { NSLog("Pavi Autostart: \(error)") }
        }
        updateIcon()
    }

    // MARK: - Menüleiste

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        updateIcon()
    }

    private func updateIcon() {
        guard let button = statusItem?.button else { return }
        let name: String
        switch voice.state {
        case .listening: name = "mic.fill"
        case .thinking: name = "sparkles"
        case .speaking: name = "speaker.wave.2.fill"
        default: name = gestures.running ? "hand.raised.fill" : "hand.raised"
        }
        button.image = NSImage(systemSymbolName: name, accessibilityDescription: "Pavi")
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let header = NSMenuItem(title: "Pavi – \(voice.state.label)", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())

        let g = item("Gestensteuerung  (⌃⌥ G)", #selector(toggleGestures))
        g.state = settings.gesturesEnabled ? .on : .off
        menu.addItem(g)
        menu.addItem(gestureTogglesItem())
        menu.addItem(item(settings.isCalibrated ? "Gesten neu kalibrieren …" : "Gesten kalibrieren …", #selector(openCalibration)))
        let v = item("Auf „Hey Pavi“ hören", #selector(toggleVoice))
        v.state = settings.voiceEnabled ? .on : .off
        menu.addItem(v)
        let h = item("Anzeige einblenden  (⌃⌥ A)", #selector(toggleHUD))
        h.state = settings.hudVisible ? .on : .off
        menu.addItem(h)
        let p = item("Kamerabild anzeigen  (⌃⌥ K)", #selector(togglePreview))
        p.state = settings.showPreview ? .on : .off
        menu.addItem(p)
        menu.addItem(.separator())
        menu.addItem(item("Jetzt sprechen  (⌃⌥ Leertaste)", #selector(talk)))
        menu.addItem(item("Neues Gespräch", #selector(newConversation)))
        menu.addItem(item("Verlauf …  (⌃⌥ H)", #selector(openHistory)))
        menu.addItem(item("Gedächtnis & Routinen …", #selector(openSettings)))
        for t in voice.timers.timers {
            let left = t.isAlarm ? VoiceAssistant.clockText(t.end) : TimeFormat.clock(voice.timers.remaining(t))
            let name = t.label ?? (t.isAlarm ? "Wecker" : "Timer")
            let ti = item("⏱ \(name) – \(left)\(t.isPaused ? " (pausiert)" : "")", nil)
            let sub = NSMenu()
            if !t.isAlarm {
                let p = item(t.isPaused ? "Fortsetzen" : "Pausieren", #selector(togglePauseTimer(_:)))
                p.representedObject = t.id
                sub.addItem(p)
            }
            let c = item("Abbrechen", #selector(cancelTimer(_:)))
            c.representedObject = t.id
            sub.addItem(c)
            ti.submenu = sub
            menu.addItem(ti)
        }
        menu.addItem(item("Stopp", #selector(stopVoice)))
        menu.addItem(.separator())
        let login = item("Beim Anmelden starten", #selector(toggleLoginItem))
        login.state = settings.launchAtLogin ? .on : .off
        menu.addItem(login)
        menu.addItem(item("Agent Studio öffnen", #selector(openAgentStudio)))
        menu.addItem(item("Einstellungen …", #selector(openSettings), key: ","))
        menu.addItem(item("Pavi beenden", #selector(quit), key: "q"))
    }

    /// Häkchen für jede einzelne Geste. Als eigene Ansicht, damit das Menü beim Anklicken offen bleibt.
    private func gestureTogglesItem() -> NSMenuItem {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 3
        stack.edgeInsets = NSEdgeInsets(top: 2, left: 26, bottom: 6, right: 16)
        for f in GestureFeature.allCases {
            let b = NSButton(checkboxWithTitle: f.label, target: self, action: #selector(toggleGestureFeature(_:)))
            b.state = settings.isGestureEnabled(f) ? .on : .off
            b.identifier = NSUserInterfaceItemIdentifier(f.rawValue)
            b.isEnabled = settings.gesturesEnabled
            b.font = .menuFont(ofSize: 13)
            stack.addArrangedSubview(b)
        }
        let all = NSButton(title: "Alle einschalten", target: self, action: #selector(enableAllGestures(_:)))
        all.controlSize = .small
        all.bezelStyle = .rounded
        all.isEnabled = settings.gesturesEnabled && !settings.disabledGestures.isEmpty
        stack.addArrangedSubview(all)
        stack.setFrameSize(stack.fittingSize)
        let item = NSMenuItem()
        item.view = stack
        return item
    }

    @objc private func toggleGestureFeature(_ sender: NSButton) {
        guard let raw = sender.identifier?.rawValue, let f = GestureFeature(rawValue: raw) else { return }
        settings.setGesture(f, enabled: sender.state == .on)
        // „Alle einschalten“-Knopf aktualisieren
        if let stack = sender.superview as? NSStackView, let all = stack.arrangedSubviews.last as? NSButton {
            all.isEnabled = !settings.disabledGestures.isEmpty
        }
    }

    @objc private func enableAllGestures(_ sender: NSButton) {
        settings.disabledGestures = []
        if let stack = sender.superview as? NSStackView {
            for case let b as NSButton in stack.arrangedSubviews where b !== sender { b.state = .on }
        }
        sender.isEnabled = false
    }

    private func item(_ title: String, _ action: Selector?, key: String = "") -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        i.target = self
        return i
    }

    @objc private func toggleGestures() { settings.gesturesEnabled.toggle() }
    @objc private func toggleVoice() { settings.voiceEnabled.toggle() }
    @objc private func togglePreview() { settings.showPreview.toggle() }
    @objc private func toggleHUD() { settings.hudVisible.toggle() }
    @objc private func talk() { voice.activate() }
    @objc private func newConversation() { voice.newConversation() }
    @objc private func stopVoice() { voice.stopEverything() }
    @objc private func openSettings() { showSettings() }
    @objc private func openCalibration() { showCalibration() }
    @objc private func openHistory() { showHistory() }
    @objc private func togglePauseTimer(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? UUID { voice.timers.togglePause(id) }
    }
    @objc private func cancelTimer(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? UUID { voice.timers.cancel(id) }
    }

    func showHistory() {
        if historyWindow == nil {
            let view = HistoryView(history: voice.history, search: TextDraft()) { [weak self] question in
                self?.voice.run(question)
            }
            let w = NSWindow(contentViewController: NSHostingController(rootView: view))
            w.title = "Pavi – Verlauf"
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            w.setContentSize(NSSize(width: 600, height: 560))
            w.isReleasedWhenClosed = false
            w.center()
            historyWindow = w
        }
        NSApp.activate(ignoringOtherApps: true)
        historyWindow?.makeKeyAndOrderFront(nil)
    }

    /// ✌️✌️-Geste: hinterlegte Website öffnen.
    func openWebsite() {
        guard let url = settings.websiteURL else {
            NSSound.beep()
            showSettings()
            return
        }
        NSSound(named: "Glass")?.play()
        NSWorkspace.shared.open(url)
    }
    @objc private func toggleLoginItem() { settings.launchAtLogin.toggle() }

    func showCalibration() {
        if calibrationWindow == nil {
            let view = CalibrationView(model: calibration, gestures: gestures, settings: settings) { [weak self] in
                self?.calibrationWindow?.close()
            }
            let w = NSWindow(contentViewController: NSHostingController(rootView: view))
            w.title = "Pavi – Gesten kalibrieren"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.center()
            calibrationWindow = w
        }
        if !permissions.camera {
            permissions.requestCamera { [weak self] in self?.apply() }
        }
        NSApp.activate(ignoringOtherApps: true)
        calibrationWindow?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        if (notification.object as? NSWindow) === calibrationWindow, calibration.phase != .intro || gestures.calibrating {
            calibration.end()
        }
    }
    @objc private func quit() { NSApp.terminate(nil) }

    /// Agent Studio (Tab „Coding“ und „Normal“) nach vorne holen bzw. starten.
    @objc private func openAgentStudio() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.agentstudio.app") {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSSound.beep()
        }
    }

    // MARK: - Steuerung durch Agent Studio

    private func handleControl(_ req: [String: Any]) -> [String: Any] {
        let cmd = req["cmd"] as? String ?? ""
        let iso = ISO8601DateFormatter()
        switch cmd {
        case "status":
            permissions.refresh()
            let timers: [[String: Any]] = voice.timers.timers.map { t in
                ["id": t.id.uuidString, "label": t.label ?? (t.isAlarm ? "Wecker" : "Timer"),
                 "remaining": voice.timers.remaining(t), "paused": t.isPaused, "alarm": t.isAlarm,
                 "end": iso.string(from: t.end)]
            }
            return [
                "ok": true,
                "version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
                "state": "\(voice.state)", "stateLabel": voice.state.label,
                "transcript": voice.transcript, "response": voice.response, "activity": voice.activity,
                "error": voice.errorMessage ?? "",
                "gestures": settings.gesturesEnabled, "gesturesRunning": gestures.running,
                "gestureError": gestures.errorMessage ?? "",
                "pose": gestures.status.handVisible ? (gestures.status.pose?.label ?? "Hand") : "",
                "voice": settings.voiceEnabled, "hud": settings.hudVisible, "preview": settings.showPreview,
                "island": settings.showIsland, "calibrated": settings.isCalibrated, "name": settings.trimmedName,
                "permissions": ["camera": permissions.camera, "microphone": permissions.microphone,
                                "speech": permissions.speech, "accessibility": permissions.accessibility,
                                "screen": permissions.screen],
                "timers": timers,
            ]
        case "set":
            let on = req["on"] as? Bool ?? true
            switch req["key"] as? String {
            case "gestures": settings.gesturesEnabled = on
            case "voice": settings.voiceEnabled = on
            case "hud": settings.hudVisible = on
            case "preview": settings.showPreview = on
            case "island": settings.showIsland = on
            default: return ["ok": false, "error": "Unbekannte Einstellung"]
            }
            return ["ok": true]
        case "ask":
            let text = (req["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return ["ok": false, "error": "Leere Frage"] }
            guard voice.state == .off || voice.state == .waiting else { return ["ok": false, "error": "busy"] }
            voice.run(text)
            return ["ok": true]
        case "talk": voice.activate(); return ["ok": true]
        case "stop": voice.stopEverything(); return ["ok": true]
        case "newConversation": voice.newConversation(); return ["ok": true]
        case "timer":
            guard let id = (req["id"] as? String).flatMap(UUID.init) else { return ["ok": false] }
            if req["action"] as? String == "cancel" { voice.timers.cancel(id) } else { voice.timers.togglePause(id) }
            return ["ok": true]
        case "memory":
            return ["ok": true, "facts": voice.memory.facts.map { ["id": $0.id.uuidString, "text": $0.text, "date": iso.string(from: $0.date)] }]
        case "memoryAdd":
            voice.memory.add(req["text"] as? String ?? "")
            return ["ok": true]
        case "memoryRemove":
            if let id = (req["id"] as? String).flatMap(UUID.init) { voice.memory.remove(id) }
            return ["ok": true]
        case "history":
            let limit = max(1, min(req["limit"] as? Int ?? 30, HistoryStore.maxEntries))
            return ["ok": true, "entries": voice.history.entries.prefix(limit).map {
                ["id": $0.id.uuidString, "question": $0.question, "answer": $0.answer, "date": iso.string(from: $0.date)]
            }]
        case "routines":
            return ["ok": true, "routines": settings.routines.map {
                ["id": $0.id.uuidString, "name": $0.name, "triggers": $0.triggers, "enabled": $0.enabled]
            }]
        case "routine":
            guard let name = req["name"] as? String, !name.isEmpty else { return ["ok": false] }
            guard voice.state == .off || voice.state == .waiting else { return ["ok": false, "error": "busy"] }
            voice.run("Starte die Routine \(name)")
            return ["ok": true]
        case "open":
            switch req["what"] as? String {
            case "history": showHistory()
            case "calibration": showCalibration()
            default: showSettings()
            }
            return ["ok": true]
        case "quit":
            DispatchQueue.main.async { NSApp.terminate(nil) }
            return ["ok": true]
        default:
            return ["ok": false, "error": "Unbekannter Befehl: \(cmd)"]
        }
    }

    private func showSettings() {
        if settingsWindow == nil {
            let view = SettingsView(settings: settings, permissions: permissions, locator: ClaudeLocator(),
                                    assistant: voice, draft: TextDraft(), memory: voice.memory, memoryDraft: TextDraft(),
                                    calibrate: { [weak self] in self?.showCalibration() }) { [weak self] in
                let s = Speaker()
                s.rate = Float(self?.settings.speechRate ?? 0.52)
                s.voiceIdentifier = self?.settings.voiceIdentifier ?? ""
                s.pitch = Float(self?.settings.speechPitch ?? 1)
                let name = self?.settings.trimmedName ?? ""
                s.say(name.isEmpty ? "Hallo, ich bin Pavi. So klinge ich." : "Hallo \(name), ich bin Pavi. So klinge ich.")
                self?.testSpeaker = s
            }
            let w = NSWindow(contentViewController: NSHostingController(rootView: view))
            w.title = "Pavi – Einstellungen"
            w.styleMask = [.titled, .closable, .miniaturizable]
            w.isReleasedWhenClosed = false
            w.center()
            settingsWindow = w
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    private var testSpeaker: Speaker?
}
