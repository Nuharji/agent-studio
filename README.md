# Pavi – Mac-Steuerung per Handgesten und Sprache

Pavi ist eine Menüleisten-App für macOS. Damit bedienst du den Mac mit **Handgesten vor der Webcam** und mit einem **Sprachassistenten**, der im Hintergrund **Claude Code** nutzt.

- Handerkennung: Apple Vision, komplett lokal.
- Spracherkennung: Apple Speech, auf Deutsch und wenn möglich auf dem Gerät.
- Antworten: Claude Code (`claude -p`), vorgelesen mit der besten installierten deutschen Stimme.

Wie der Auftrag entstanden ist, steht in [PROMPT.md](PROMPT.md).

![HUD: bereit, Klick-Geste beim Zuhören, Antwort](docs/hud-vorschau.png)

Das HUD oben rechts ist türkis-grün und kantig gestaltet. Der Kern rechts oben zeigt, was Pavi gerade tut:
- ruhiges Pulsieren: wartet auf „Hey Pavi“
- Wellen: hört zu
- schnell drehende Segmente: denkt nach
- kräftiges Pulsieren: spricht

**Ansprache:** Pavi spricht dich mit deinem Namen an, sowohl in Claudes Antworten als auch in seinen eigenen Sätzen. Standardmäßig nimmt Pavi deinen Vornamen aus dem macOS-Benutzerkonto. Ändern kannst du ihn unter *Einstellungen → Sprache → Ansprache*.

## Installieren

```bash
./build.sh run
```

Das Skript baut die App, signiert sie, installiert sie nach `~/Applications/Pavi.app` und startet sie. Nötig sind nur die Xcode Command Line Tools; Xcode selbst brauchst du nicht.

Beim ersten Start fragt Pavi nach diesen Berechtigungen:

| Berechtigung | Wofür |
|---|---|
| Kamera | Handerkennung |
| Mikrofon | Weckwort und Sprachbefehle |
| Spracherkennung | Sprache in Text umwandeln |
| **Bedienungshilfen** | Maus und Tastatur steuern. Musst du unter *Systemeinstellungen → Datenschutz & Sicherheit → Bedienungshilfen* selbst für **Pavi** einschalten. |

> **Feste Signatur, damit Berechtigungen erhalten bleiben:** Lege einmalig ein eigenes Signatur-Zertifikat an:
>
> ```bash
> ./scripts/create-signing-cert.sh
> ```
>
> Das Zertifikat heißt „Pavi Local Signing“, liegt in deinem Anmelde-Schlüsselbund und gilt nur auf diesem Mac. `build.sh` nimmt es automatisch. Danach erkennt macOS jede neu gebaute Version als dieselbe App, und deine Berechtigungen bleiben erhalten. Ohne Zertifikat signiert `build.sh` ad hoc. Dann musst du nach jedem Neubauen unter *Bedienungshilfen* den Pavi-Eintrag mit „–“ entfernen und Pavi neu erlauben.

Den Status aller Berechtigungen siehst du in den Einstellungen unter *Allgemein*. Du erreichst sie über das Menüleisten-Symbol ✋ → *Einstellungen …*.

## Gesten

Halte die Hand etwa 40–70 cm vor die Kamera, mit der Handfläche zur Kamera.

| Geste | Aktion |
|---|---|
| ✋ Hand bewegen | Mauszeiger bewegen (relativ, wie ein Trackpad) |
| 👌 Daumen + Zeigefinger zusammen | Linksklick. Zweimal schnell = Doppelklick. Halten + bewegen = Ziehen |
| Daumen + Mittelfinger zusammen | Rechtsklick |
| ✌️ Zeige- + Mittelfinger gestreckt, Hand bewegen | Scrollen (hoch/runter und seitlich) |
| ✊ Faust | Zeiger anhalten, z. B. um die Hand neu zu positionieren |
| 🖐 Offene Hand schnell nach links/rechts | Schreibtisch (Space) wechseln |
| 🖐 Offene Hand schnell nach oben | Mission Control |
| 🤙 Daumen + kleiner Finger, kurz halten | Sprachassistent aktivieren |

Oben rechts zeigt ein kleines Fenster das Kamerabild mit Hand-Skelett und der erkannten Geste. Die Skelettfarbe zeigt den Modus: grün = Zeiger, gelb = Klick, cyan = Scrollen, orange = Pause, pink = Assistent.

**Kamerabild minimieren:** Du hast vier Möglichkeiten:
- auf **–** unten rechts in der Kamerakarte klicken (auch mit dem Gesten-Zeiger)
- **⌃⌥ K** drücken
- „Hey Pavi, Kamera minimieren“ sagen
- im ✋-Menü „Kamerabild anzeigen“ abhaken

Die Gesten laufen dabei weiter, und es bleibt eine kleine Leiste mit der erkannten Geste. Mit **+** in dieser Leiste klappst du das Kamerabild wieder auf. Das Kamerabild ist standardmäßig nicht gespiegelt. Unter *Einstellungen → Gesten → Kamera* kannst du es wie einen Spiegel anzeigen lassen. Die Bewegungsrichtung des Zeigers hängt davon nicht ab.

**Einzelne Gesten ausschalten:** Klick auf ✋ in der Menüleiste oder drück **⌃⌥ M**. Unter „Gestensteuerung“ steht jede Geste mit einem Häkchen. Das Menü bleibt beim Anklicken offen, sodass du mehrere Gesten nacheinander umschalten kannst. „Alle einschalten“ macht alles wieder an. Dieselben Schalter findest du in den Einstellungen unter *Gesten*.

**Feintuning** findest du unter *Einstellungen → Gesten*: Zeigertempo, Glättung, Klick-Empfindlichkeit und Scrolltempo. Mit *Messwerte anzeigen* erscheinen im Kamerafenster die Rohwerte der Erkennung. Die Schwellwerte stehen in [`HandGeometry.swift`](Sources/PaviCore/HandGeometry.swift) (`PoseThresholds`).

## Sprachassistent

- **Aktivieren:** „**Hey Pavi**“ oder „**Hey Claude**“ sagen (auch „Hallo …“ oder „Okay …“), die 🤙-Geste machen oder **⌃⌥ Leertaste** drücken.
- Sprich danach deinen Befehl. Nach einer kurzen Pause schickt Pavi ihn ab.
- **⌃⌥ Leertaste** während Pavi spricht: Pavi verstummt und hört dir wieder zu.
- **⌃⌥ G**: Gestensteuerung an/aus.
- **⌃⌥ M**: Mini-Menü öffnen, z. B. um einzelne Gesten abzuschalten.
- **⌃⌥ K**: Kamerabild minimieren bzw. aufklappen.

Diese Befehle führt Pavi sofort selbst aus, ohne Claude:

| Sag … | Pavi … |
|---|---|
| „öffne Safari“, „starte Notizen“ | öffnet die App (auch mit deutschem Namen) |
| „schreibe Hallo Welt“ | tippt den Text ins aktive Feld |
| „drücke Enter“ (Escape, Tab, Leertaste …) | drückt die Taste |
| „Gesten aus“ / „Gesten an“ (auch „Gestensteuerung …“, „Kamera …“) | schaltet die Gestensteuerung |
| „Spracherkennung aus“ / „… an“ (auch „Stimmerkennung …“, „Mikrofon aus“, „hör nicht mehr zu“) | schaltet das Weckwort „Hey Pavi“ |
| „alles aus“ / „alles an“ | schaltet Gesten und Spracherkennung zusammen |
| „neues Gespräch“ | startet ein neues Claude-Gespräch |
| „stopp“ | bricht alles ab |

Ist die Spracherkennung aus, hört Pavi nicht mehr auf „Hey Pavi“. Zurückholen kannst du Pavi mit der 🤙-Geste oder mit **⌃⌥ Leertaste**. Sag danach „Spracherkennung an“.

Alles andere geht an **Claude Code**, zum Beispiel „Wie wird das Wetter morgen?“, „Mach die Musik leiser“, „Erinnere mich um 17 Uhr ans Training“ oder „Welche Dateien habe ich heute geändert?“. Pavi liest die Antwort vor. Das Gespräch bleibt erhalten, sodass Rückfragen funktionieren. Nach 15 Minuten Pause beginnt automatisch ein neues Gespräch.

### Was darf Claude?

Einstellbar unter *Einstellungen → Claude Code*:

- **Standard:** lesen, suchen, Websuche sowie `open`, `osascript`, `shortcuts`, `date`, `ls`, `mdfind`, `pmset` und `cal`. Damit kann Claude Apps öffnen und per AppleScript steuern. Werkzeuge, die nicht in der Liste stehen, lehnt Claude Code automatisch ab.
- **Volle Kontrolle** (`--dangerously-skip-permissions`): Claude darf dann alles ohne Rückfrage. Schalte das nur bewusst ein.

Achtung: Wer `osascript` erlaubt, erlaubt indirekt sehr viel, denn AppleScript kann auch Shell-Befehle ausführen. Entferne den Eintrag, wenn du das nicht möchtest.

Pavi findet die `claude`-CLI automatisch: zuerst in `~/.local/bin`, Homebrew und npm, sonst nimmt es die Version, die die Claude-Desktop-App mitbringt. Einen eigenen Pfad kannst du in den Einstellungen eintragen. Standardmodell ist *Sonnet*, weil es für Sprache schnell genug ist.

## Fehlersuche

```bash
~/Applications/Pavi.app/Contents/MacOS/Pavi --diagnose
```

zeigt die gefundene Claude-CLI und die Stimmen. Die Berechtigungen sind nur aussagekräftig, wenn Pavi selbst sie abfragt, also in den Einstellungen.

```bash
~/Applications/Pavi.app/Contents/MacOS/Pavi --ask "Wie spät ist es?"
```

testet die Kette Claude → Sprachausgabe ganz ohne Mikrofon.

```bash
~/Applications/Pavi.app/Contents/MacOS/Pavi --render-hud ~/Desktop/hud.png
```

rendert das HUD mit Beispieldaten als Bild.

- **Zeiger bewegt sich nicht, obwohl die Hand erkannt wird:** Die Bedienungshilfen-Berechtigung fehlt. Nach einem Neubauen musst du sie neu erteilen (siehe oben).
- **Weckwort wird nicht erkannt:** Unter *Systemeinstellungen → Tastatur → Diktat* muss Deutsch geladen sein. Alternativ trägst du eigene Weckwörter in den Einstellungen ein.
- **Klicks lösen zu leicht oder zu schwer aus:** Passe den Regler *Klick-Empfindlichkeit* an.
- **Stimme klingt blechern:** Pavi wählt automatisch die natürlichste installierte deutsche Stimme. Die einfachen Stimmen und die roboterhaften „Eloquence“-Stimmen (Shelley, Eddy, Grandpa …) kommen dabei zuletzt. Wirklich gut klingt es erst mit einer Premium-Stimme. Den Knopf zum Laden findest du unter *Einstellungen → Sprache → Stimmen laden …*.
- **Andere Stimme gewünscht:** Wähle sie unter *Einstellungen → Sprache → Stimme* aus und probier sie mit „Stimme testen“.

## Entwicklung

```bash
./build.sh test
```

führt die Tests der Kernlogik aus: Posen, Klick, Doppelklick, Ziehen, Scrollen, Wischen, Weckwort, lokale Befehle und den Claude-Stream-Parser.

```
Sources/PaviCore/     testbare Logik ohne Hardware
  HandGeometry.swift    Gelenke, Kennzahlen, Posen-Erkennung
  GestureEngine.swift   Zustandsmaschine: Posen → Maus/Scroll/Systemaktionen
  OneEuroFilter.swift   Glättung des Zeigers
  VoiceLogic.swift      Weckwort, lokale Befehle, Claude-Stream-Parser, Text fürs Vorlesen
Sources/Pavi/         macOS-App
  HandTracker.swift     Kamera + Vision
  SystemInput.swift     CGEvent: Maus, Scrollen, Tasten, Text
  GestureController.swift
  SpeechIO.swift        Spracherkennung + Sprachausgabe
  VoiceAssistant.swift  Ablauf des Assistenten, App-Suche
  ClaudeRunner.swift    claude -p im Hintergrund (stream-json, --resume)
  HUD.swift, SettingsView.swift, Permissions.swift, AppDelegate.swift
```

Gebaut wird in `~/Library/Caches/pavi-build`. Der Projektordner liegt in iCloud, und iCloud hängt Dateiattributen an, die die Code-Signatur stören.
