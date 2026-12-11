# Verbesserter Prompt

## Original

> dein ziehl ist es eine app zu bauen die es mir erlaubt per gestensteuerung mein gesamten mac zu bedinen diese app muss auserdem ein Sprchassistenten haben er soll mit claude code im hintergrund funkzionieren per sprache aktiviert werden und per sprache antworten

## Verbesserte Version

**Ziel:** Baue eine native macOS-App namens **Pavi** (Swift, läuft auf Apple Silicon unter macOS 27), mit der ich meinen gesamten Mac ohne Maus und Tastatur bedienen kann – per **Handgesten vor der Webcam** und per **Sprachassistent**, der im Hintergrund **Claude Code** nutzt.

### 1. Gestensteuerung (Kamera, lokal, ohne Zusatzhardware)
- Handerkennung mit Apples Vision-Framework (`VNDetectHumanHandPoseRequest`) über die eingebaute Kamera, komplett lokal.
- Gesten:
  | Geste | Aktion |
  |---|---|
  | Hand bewegen | Mauszeiger bewegen (geglättet, kein Zittern) |
  | Daumen + Zeigefinger zusammen (Pinch) | Linksklick; schnell zweimal = Doppelklick; halten + bewegen = Ziehen |
  | Daumen + Mittelfinger zusammen | Rechtsklick |
  | Zeige- + Mittelfinger gestreckt („Victory“) und Hand bewegen | Scrollen (vertikal und horizontal) |
  | Faust | Zeiger „einfrieren“ (Hand neu positionieren, wie Maus anheben) |
  | Offene Hand schnell nach links/rechts wischen | Schreibtisch (Space) wechseln |
  | Offene Hand schnell nach oben/unten wischen | Mission Control / App-Exposé |
  | 🤙 „Telefon“-Geste (Daumen + kleiner Finger) kurz halten | Sprachassistent aktivieren |
- Einstellbar: Glättung, Empfindlichkeit, aktiver Bereich im Kamerabild, Wischgesten an/aus, Kamera-Vorschau an/aus.
- Sichtbares Feedback: kleines schwebendes Fenster mit Kamerabild, Hand-Skelett und erkannter Geste.

### 2. Sprachassistent mit Claude Code
- **Aktivierung per Sprache** mit Weckwort („Hey Pavi“ oder „Hey Claude“), zusätzlich per Geste und per Tastenkürzel (⌃⌥Leertaste).
- Spracherkennung auf Deutsch mit Apples Speech-Framework (wenn möglich on-device); das Kommando endet automatisch nach einer kurzen Sprechpause.
- Schnelle lokale Befehle ohne Claude: „öffne …“, „schreibe …“, „Gestensteuerung an/aus“, „neues Gespräch“, „stopp“.
- Alles andere geht an **Claude Code im Hintergrund** (`claude -p`, Antwort als JSON), mit Gesprächsgedächtnis über `--resume`, einem System-Prompt für kurze, gesprochene Antworten ohne Markdown und konfigurierbaren erlaubten Werkzeugen (damit Claude z. B. Apps öffnen oder AppleScript ausführen darf).
- **Antwort per Sprache** (AVSpeechSynthesizer, beste installierte deutsche Stimme); während Pavi spricht, hört es nicht aufs Weckwort, damit es sich nicht selbst triggert.

### 3. App-Rahmen
- Menüleisten-App (kein Dock-Symbol) mit Status, Ein/Aus-Schaltern und Einstellungsfenster.
- Fragt sauber nach Berechtigungen (Kamera, Mikrofon, Spracherkennung, Bedienungshilfen) und erklärt, wofür sie nötig sind.
- Findet die Claude-Code-CLI automatisch (PATH, Homebrew, `~/.local/bin`, die von der Claude-Desktop-App mitgelieferte Version); Pfad ist manuell überschreibbar.
- Build ohne Xcode: Swift Package + Skript `build.sh`, das ein signiertes `Pavi.app` erzeugt.

### 4. Lieferumfang & Abnahme
- Quellcode, `build.sh`, `README.md` (Installation, Berechtigungen, Gestenübersicht, Fehlerbehebung).
- Die App kompiliert ohne Fehler, startet, und die Logik (Gestenklassifikation, Befehlsauswertung, Claude-Aufruf) ist getestet, soweit das ohne Kamera vor einer echten Hand möglich ist.
