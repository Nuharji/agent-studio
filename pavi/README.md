# Pavi – Mac-Steuerung per Handgesten und Sprache

Pavi ist eine Menüleisten-App für macOS. Damit bedienst du den Mac mit **Handgesten vor der Webcam** und mit einem **Sprachassistenten**, der im Hintergrund **Claude Code** nutzt.

> **Teil von Agent Studio (ab Pavi 2.0):** Pavi ist der Tab **„Normal“** in Agent Studio; „Coding“ ist der Rest von Agent Studio. Pavi läuft weiter als eigene Helfer-App (eigene Berechtigungen, Menüleiste, Notch), Agent Studio steuert es über einen lokalen Socket (`~/Library/Application Support/Pavi/control.sock`, siehe [`ControlServer.swift`](Sources/Pavi/ControlServer.swift)): Status, Fragen, Schalter, Timer, Routinen, Gedächtnis und Verlauf. Im ✋-Menü öffnet „Agent Studio öffnen“ das Fenster.
>
> **Keine eigene Pavi-App mehr (ab Agent Studio 1.12):** Pavi wird mit Agent Studio installiert – auf dem Mac liegt es in der App (`Agent Studio.app/Contents/Helpers/Pavi.app`). Eine ältere eigene Pavi-App in `~/Applications` bietet der Tab „Normal“ an, in den Papierkorb zu legen; Einstellungen, Gedächtnis und Verlauf (`~/Library/Application Support/Pavi`) bleiben.

- Handerkennung: Apple Vision, komplett lokal.
- Spracherkennung: Apple Speech, auf Deutsch und wenn möglich auf dem Gerät.
- Antworten: Claude Code (`claude -p`), vorgelesen mit der besten installierten deutschen Stimme.

Wie der Auftrag entstanden ist, steht in [PROMPT.md](PROMPT.md).

![Oben: Dynamic Island in Ruhe (künstlicher Notch), mit Timer, mit Geste, mit Kamerabild, beim Antworten, mit Plugin-Hinweis und mit Warnung. Unten: das klassische HUD](docs/hud-vorschau.png)

**Alles im Notch:** Pavi zeigt alles in einer Dynamic Island, die aus dem Notch wächst, wie beim iPhone: oben schwarz wie der Notch, nach unten in Pavis Nachtblau, mit leuchtendem blauem Rand, Pavi-Schriftzug und einer Lichtwelle, die beim Zuhören und Sprechen mitschwingt. In Ruhe atmet ein schmaler blauer Lichtstreifen unter dem Notch, solange Pavi auf „Hey Pavi“ hört. Die blaue Kugel zeigt, was Pavi gerade tut: ruhiges Atmen heißt wartet, Ringe nach außen hört zu, ein kreisender Lichtbogen denkt nach, kräftiges Pulsieren spricht.

- **In Ruhe** ist nur der Notch zu sehen.
- **Timer und Gesten** stehen links und rechts neben dem Notch: links die aktuelle Geste (z. B. „Zeiger“, „Klick“) bzw. der Timer-Name, rechts der Countdown.
- **Kamerabild:** Ist eine Hand im Bild, klappt die Island mit Kamerabild und Hand-Skelett auf. Ohne Hand klappt sie wieder zu. Mit ⌃⌥ K schaltest du das Kamerabild ab; dann steht nur die Geste neben dem Notch.
- **Sprache:** Hört Pavi zu, denkt nach oder antwortet, zeigt die Island Gesagtes und Antwort.
- **Hinweise und Warnungen**, z. B. „Blender-Plugin aktiv“ oder eine fehlende Berechtigung, fahren kurz bzw. so lange aus, bis das Problem behoben ist.

Hat dein Mac keinen Notch (ältere MacBooks, externe Monitore), zeichnet Pavi oben in der Mitte der Menüleiste einen künstlichen Notch, und die Island lebt komplett darin. Er ist so hoch wie die Menüleiste und 180 Punkte breit; Klicks gehen durch ihn hindurch. Bei vielen Menüpunkten kann er die mittleren verdecken, weil macOS ihn nicht kennt.

Wer lieber das frühere HUD oben rechts möchte (dunkle Karten mit Kamerabild, Timern und Antwort), schaltet *Einstellungen → Allgemein → Alles im Notch* aus. ⌃⌥ A blendet die Anzeige ganz aus und wieder ein.

**Ansprache:** Pavi spricht dich mit deinem Namen an, sowohl in Claudes Antworten als auch in seinen eigenen Sätzen. Standardmäßig nimmt Pavi deinen Vornamen aus dem macOS-Benutzerkonto. Ändern kannst du ihn unter *Einstellungen → Sprache → Ansprache*.

## Installieren

```bash
./build.sh run
```

Pavi kommt mit Agent Studio – es gibt kein eigenes Installieren mehr. Für die Entwicklung baut das Skript die App, signiert sie, legt sie für die Entwicklerversion von Agent Studio nach `~/Library/Application Support/com.agentstudio.app/Pavi/Pavi.app` und startet sie (das macht auch „Pavi bauen“ im Tab „Normal“). `./build.sh agent-studio` legt sie nach `dist/`; `tauri build` ruft das auf dem Mac selbst auf und packt Pavi in die App. Nötig sind nur die Xcode Command Line Tools; Xcode selbst brauchst du nicht.

Beim ersten Start fragt Pavi nach diesen Berechtigungen:

| Berechtigung | Wofür |
|---|---|
| Kamera | Handerkennung |
| Mikrofon | Weckwort und Sprachbefehle |
| Spracherkennung | Sprache in Text umwandeln |
| **Bedienungshilfen** | Maus und Tastatur steuern. Musst du unter *Systemeinstellungen → Datenschutz & Sicherheit → Bedienungshilfen* selbst für **Pavi** einschalten. |
| Bildschirmaufnahme *(optional)* | Nur für „Hey Pavi, was steht hier?“. Pavi fragt erst, wenn du die Funktion zum ersten Mal benutzt. Nach dem Erlauben musst du Pavi einmal neu starten. |

**Autostart:** Pavi startet automatisch, wenn du dich am Mac anmeldest. Abschalten kannst du das im ✋-Menü unter „Beim Anmelden starten“ oder unter *Einstellungen → Allgemein*. Pavi steht dann in den Systemeinstellungen unter *Allgemein → Anmeldeobjekte*.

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
| 👆 „L“-Form: Zeigefinger gestreckt, Daumen abgespreizt, übrige Finger eingerollt | **Zoomen:** Daumen und Zeigefinger auseinander → hineinzoomen (⌘ +), zusammen → herauszoomen (⌘ −). Der Zeiger bleibt dabei stehen. Funktioniert überall, wo ⌘ + und ⌘ − zoomen (Safari, Chrome, Vorschau, Pages …). |

**✌️✌️ Website öffnen (zwei Hände):** Forme mit beiden Händen eine Schere ✌️ (Zeige- und Mittelfinger gestreckt, die anderen Finger eingerollt). Dann:
1. Schiebe die Scheren ineinander.
2. Zieh sie auseinander.
3. Schieb sie wieder ineinander.

Danach öffnet Pavi die Website, die du unter *Einstellungen → Gesten → ✌️✌️ Website-Geste* einträgst, z. B. `youtube.com`; `https://` ergänzt Pavi selbst. Jeder Schritt muss innerhalb von 2 Sekunden kommen. Im HUD siehst du beide Hände und den Fortschritt (Bereit → 1/3 → 2/3 → Website ↗). Solange die Geste läuft, pausiert die Ein-Hand-Steuerung, damit ✌️ nicht scrollt. Pavi sucht nur dann nach zwei Händen, wenn eine Website eingetragen ist und die Geste im ✋-Menü eingeschaltet ist; sonst kostet das unnötig Rechenzeit.

**Gesten kalibrieren:** Jede Hand ist anders. Unter ✋-Menü → *Gesten kalibrieren …* (oder *Einstellungen → Gesten → Kalibrieren …*, oder „Hey Pavi, kalibrieren“) misst Pavi deine Hand in vier Haltungen: offene Hand, Faust, Klick-Geste und Telefon-Geste. Pro Haltung hast du drei Sekunden Zeit, dann kurz still halten. Danach siehst du live, welche Geste Pavi mit den neuen Werten erkennt, und kannst sie übernehmen. Während der Kalibrierung steuert Pavi die Maus nicht. „Kalibrierung zurücksetzen“ stellt die Standardwerte wieder her.

Oben rechts zeigt ein kleines Fenster das Kamerabild mit Hand-Skelett und der erkannten Geste. Die Skelettfarbe zeigt den Modus: grün = Zeiger, gelb = Klick, cyan = Scrollen, orange = Pause, pink = Assistent.

**Kamerabild minimieren:** Du hast vier Möglichkeiten:
- auf **–** unten rechts in der Kamerakarte klicken (auch mit dem Gesten-Zeiger)
- **⌃⌥ K** drücken
- „Hey Pavi, Kamera minimieren“ sagen
- im ✋-Menü „Kamerabild anzeigen“ abhaken

Die Gesten laufen dabei weiter, und es bleibt eine kleine Leiste mit der erkannten Geste. Mit **+** in dieser Leiste klappst du das Kamerabild wieder auf. Das Kamerabild ist standardmäßig nicht gespiegelt. Unter *Einstellungen → Gesten → Kamera* kannst du es wie einen Spiegel anzeigen lassen. Die Bewegungsrichtung des Zeigers hängt davon nicht ab.

**Einzelne Gesten ausschalten:** Klick auf ✋ in der Menüleiste oder drück **⌃⌥ M**. Unter „Gestensteuerung“ steht jede Geste mit einem Häkchen. Das Menü bleibt beim Anklicken offen, sodass du mehrere Gesten nacheinander umschalten kannst. „Alle einschalten“ macht alles wieder an. Dieselben Schalter findest du in den Einstellungen unter *Gesten*.

**Feintuning** findest du unter *Einstellungen → Gesten*: Zeigertempo, Glättung, Klick-Empfindlichkeit und Scrolltempo. Mit *Messwerte anzeigen* erscheinen im Kamerafenster die Rohwerte der Erkennung. Die Schwellwerte stehen in [`HandGeometry.swift`](Sources/PaviCore/HandGeometry.swift) (`PoseThresholds`).

**So bleibt die Erkennung ruhig:**
- Pavi nimmt das volle 4:3-Kamerabild (1760×1328) mit fest eingestellten 30 Bildern/s. Dadurch bleibt die Hand auch weiter oben und unten im Bild.
- Jedes Fingergelenk wird leicht geglättet. Unsichere Gelenke zählen dabei weniger ([`HandSmoother.swift`](Sources/PaviCore/HandSmoother.swift)).
- Ist ein Gelenk kurz verdeckt, ergänzt Pavi es aus dem letzten Bild. Fehlt die Hand nur für ein Bild, wird sie überbrückt.
- Die Handgröße wird auch aus der Handbreite geschätzt. So werden Klicks auch dann erkannt, wenn die Hand zur Kamera gekippt ist.

Gutes Licht von vorn hilft am meisten. Bei wenig Licht liefert die Kamera weniger Bilder pro Sekunde und unschärfere Finger.

## Sprachassistent

- **Aktivieren:** „**Hey Pavi**“ oder „**Hey Claude**“ sagen (auch „Hallo …“ oder „Okay …“), die 🤙-Geste machen oder **⌃⌥ Leertaste** drücken.
- Sprich danach deinen Befehl. Nach einer kurzen Pause schickt Pavi ihn ab.
- **Rückfragen ohne Weckwort:** Nach einer Antwort hört Pavi noch etwa 5 Sekunden weiter zu, mit einem leisen „Tink“. So geht „Wie wird das Wetter?“ – „Und morgen?“ ohne erneutes „Hey Pavi“. Mit „Danke“ oder „Nein, das war’s“ ist Schluss. Dauer und Schalter findest du unter *Einstellungen → Sprache*.
- **Eigene Schlüsselwörter:** Unter *Einstellungen → Sprache → Schlüsselwörter* fügst du eigene Wörter hinzu, z. B. „Jarvis“. Sie funktionieren wie „Pavi“: allein („Jarvis, wie spät ist es?“) oder mit Begrüßung („Hey Jarvis …“, „Hallo …“, „Okay …“). Gezählt werden nur ganze Wörter. „Pavi“ und „Hey Claude“ kannst du einzeln abschalten. Für Alltagswörter wie „Computer“ schaltest du *nur mit „Hey“ davor* ein, damit Pavi nicht ständig anspringt. Darunter zeigt ein Live-Test, was die Erkennung gerade hört und ob dein Wort erkannt wurde. Ungewöhnliche Namen schreibt die Spracherkennung manchmal anders. Trag dann die Schreibweise, die im Test erscheint, als weiteres Schlüsselwort ein.
- **Unterbrechen:** Während Pavi nachdenkt oder spricht, kannst du „**Stopp**“ sagen (auch „hör auf“, „sei still“, „danke, das reicht“). Pavi verstummt dann und bricht ab. Mit „**Hey Pavi**, …“ gibst du direkt einen neuen Befehl. Was Pavi selbst gerade sagt, filtert er heraus, damit er sich nicht selbst unterbricht. Am zuverlässigsten klappt das mit Kopfhörern. Abschalten kannst du es unter *Einstellungen → Sprache*.
- **⌃⌥ Leertaste** während Pavi spricht: Pavi verstummt und hört dir wieder zu.
- **⌃⌥ G**: Gestensteuerung an/aus.
- **⌃⌥ M**: Mini-Menü öffnen, z. B. um einzelne Gesten abzuschalten.
- **⌃⌥ K**: Kamerabild minimieren bzw. aufklappen.
- **⌃⌥ H**: Verlauf öffnen.
- **⌃⌥ A**: Anzeige (Island bzw. HUD) komplett aus- bzw. einblenden. Das geht auch mit dem kleinen **✕** im HUD (neben den Hand- und Mikrofon-Symbolen), per Sprache („HUD ausblenden“, „Anzeige einblenden“, „versteck dich“, „zeig dich wieder“) oder im ✋-Menü unter „HUD anzeigen“. Bei ausgeblendetem HUD laufen Gesten und Sprache weiter; den Zustand zeigt dann nur das Menüleisten-Symbol.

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
| „kalibrieren“ / „Gesten kalibrieren“ | öffnet die Gesten-Kalibrierung |
| „Timer 10 Minuten“, „Timer für eine halbe Stunde“ | startet einen Timer; der Countdown steht im HUD |
| „Erinnere mich in 20 Minuten an die Wäsche“ | Timer mit Erinnerungstext |
| „Weck mich um 7 Uhr 30“, „Wecker um halb acht“ | Wecker (Pavi klingelt und sagt die Uhrzeit) |
| „Erinnere mich um 17 Uhr an das Training“ | Erinnerung zu einer Uhrzeit (heute oder morgen) |
| „Wie lange noch?“ / „Timer stoppen“ | Restzeit ansagen / alle Timer abbrechen |
| „Spiele California Gurls auf YouTube Music“ (oder nur „Spiele …“) | sucht den Titel, öffnet ihn direkt und startet die Wiedergabe |
| „Pause“ / „Pausieren“, „Fortsetzen“ / „Spiel weiter“, „Nächstes Lied“, „Vorheriges Lied“ | steuert die Wiedergabe. Pause und Fortsetzen laufen über den Play/Pause-Knopf der Webseite im Browser, sonst über die Medientasten. „Fortsetzen“ ohne Musik, aber mit pausiertem Timer setzt den Timer fort. |
| „Timer pausieren“ / „Timer weiter“ | hält Timer an bzw. lässt sie weiterlaufen |
| „Merk dir, dass ich in Dresden wohne“ | speichert die Notiz im Gedächtnis |
| „Vergiss das“ / „Vergiss, dass …“ / „Vergiss alles über mich“ | löscht die letzte, eine bestimmte oder alle Notizen |
| „Guten Morgen“, „Feierabend“ (eigene Auslöser) | startet die passende Routine |
| „stopp“ | bricht alles ab |

Ist die Spracherkennung aus, hört Pavi nicht mehr auf „Hey Pavi“. Zurückholen kannst du Pavi mit der 🤙-Geste oder mit **⌃⌥ Leertaste**. Sag danach „Spracherkennung an“.

Alles andere geht an **Claude Code**, zum Beispiel „Wie wird das Wetter morgen?“, „Mach die Musik leiser“, „Erinnere mich um 17 Uhr ans Training“ oder „Welche Dateien habe ich heute geändert?“. Pavi liest die Antwort **schon vor, während Claude sie noch schreibt**: Jeder fertige Satz wird sofort gesprochen. Das Gespräch bleibt erhalten, sodass Rückfragen funktionieren. Nach 15 Minuten Pause beginnt automatisch ein neues Gespräch.

**Fragen zum Bildschirm:** „Hey Pavi, was steht hier?“, „Lies mir das vor“, „Was bedeutet diese Fehlermeldung?“ oder „Fass diese Seite zusammen“. Pavi macht dann ein Bildschirmfoto von dem Bildschirm, auf dem der Mauszeiger ist. Pavis eigenes HUD ist darauf nicht zu sehen. Claude Code bekommt das Foto mit der Frage. Gespeichert wird nur das jeweils letzte Foto, unter `~/Library/Caches/Pavi/screens/`. Dafür ist die Berechtigung *Bildschirmaufnahme* nötig.

### Musik

„Hey Pavi, spiele California Gurls auf YouTube Music“ erledigt Pavi selbst, ohne Claude:
1. Pavi sucht den Titel auf YouTube und nimmt den ersten echten Treffer, keine Werbung.
2. Pavi öffnet ihn direkt als Wiedergabe in deinem Standardbrowser.
3. Pavi liest über die Bedienungshilfen den Play/Pause-Knopf der Seite. Steht er auf „Wiedergeben“, weil der Browser automatisches Abspielen blockiert, drückt Pavi ihn, bis er „Pausieren“ zeigt. Das funktioniert auch, wenn der Browser nicht vorne ist.

Auf den Ton allein verlässt sich Pavi nicht: Chromium-Browser wie Helium melden beim Laden der Seite kurz „Ton läuft“, auch wenn gar nichts spielt. Nur wenn der Browser keinen Knopf zeigt, tippt Pavi wie früher die Wiedergabe-Taste der Seite (Leertaste bzw. „k“), und zwar nur, wenn der Browser vorne ist. Ohne Dienstangabe nimmt Pavi den Standarddienst aus *Einstellungen → Sprache → Musik*; dort kannst du auch „Claude entscheiden lassen“ wählen. Anfragen für Spotify oder Apple Music gehen weiter an Claude. Während Musik läuft, hört Pavi nach dem Start keine Rückfrage ab, damit der Liedtext nicht als Befehl verstanden wird.

### Gedächtnis

Mit „Hey Pavi, merk dir, dass …“ speicherst du Dinge über dich, zum Beispiel Wohnort, Vorlieben oder Namen. Pavi gibt sie Claude bei jeder Frage mit. Fragen wie „Was ist mein Lieblingsessen?“ oder „Was weißt du über mich?“ funktionieren deshalb. Alle Notizen kannst du unter *Einstellungen → Gedächtnis* ansehen, ergänzen und löschen. Sie liegen nur auf diesem Mac, in `~/Library/Application Support/Pavi/gedaechtnis.json`.

### Routinen

Unter *Einstellungen → Routinen* legst du Abläufe an. Jede Routine hat einen Namen, Auslöser und Anweisungen an Claude. Zwei Beispiele sind schon dabei:
- **Guten Morgen:** Wetter, heutige Termine und fällige Erinnerungen.
- **Feierabend:** Termine morgen, offene Erinnerungen und ein schöner Feierabend.

Gestartet wird eine Routine mit „Hey Pavi, guten Morgen“ oder „Hey Pavi, starte die Routine Feierabend“. Claude erledigt die Anweisungen mit den Werkzeugen, die unter *Claude Code* erlaubt sind. Beim ersten Zugriff auf Kalender oder Erinnerungen fragt macOS einmal nach der Berechtigung.

### Timer & Wecker

Timer und Wecker laufen lokal in Pavi, ohne Claude, und starten sofort. Läuft einer ab, klingelt Pavi und sagt, wofür er gestellt war. Spricht Pavi gerade, kommt die Meldung direkt danach. Die laufenden Timer siehst du mit Countdown im HUD und im ✋-Menü. Dort kannst du sie auch einzeln pausieren, fortsetzen oder abbrechen. Per Sprache geht das mit „Timer pausieren“ und „Timer weiter“. Wecker laufen nach der Uhr und lassen sich nicht pausieren. Beendest du Pavi, gehen die Timer verloren.

### Verlauf

**⌃⌥ H** oder ✋-Menü → *Verlauf …* zeigt alle Fragen und Antworten mit Suche. Jeden Eintrag kannst du kopieren oder mit „Nochmal fragen“ erneut stellen. Gespeichert werden die letzten 300 Einträge, nur auf diesem Mac: `~/Library/Application Support/Pavi/verlauf.json`.

### Was darf Claude?

Einstellbar unter *Einstellungen → Claude Code*:

- **Standard:** lesen, suchen, Websuche sowie `open`, `osascript`, `shortcuts`, `date`, `ls`, `mdfind`, `pmset` und `cal`. Damit kann Claude Apps öffnen und per AppleScript steuern. Werkzeuge, die nicht in der Liste stehen, lehnt Claude Code automatisch ab.
- **Volle Kontrolle** (`--dangerously-skip-permissions`): Claude darf dann alles ohne Rückfrage. Schalte das nur bewusst ein.

Achtung: Wer `osascript` erlaubt, erlaubt indirekt sehr viel, denn AppleScript kann auch Shell-Befehle ausführen. Entferne den Eintrag, wenn du das nicht möchtest.

Pavi findet die `claude`-CLI automatisch: zuerst in `~/.local/bin`, Homebrew und npm, sonst nimmt es die Version, die die Claude-Desktop-App mitbringt. Einen eigenen Pfad kannst du in den Einstellungen eintragen. Standardmodell ist *Sonnet*, weil es für Sprache schnell genug ist.

## Fehlersuche

```bash
"/Applications/Agent Studio.app/Contents/Helpers/Pavi.app/Contents/MacOS/Pavi" --diagnose
```

zeigt die gefundene Claude-CLI und die Stimmen. Die Berechtigungen sind nur aussagekräftig, wenn Pavi selbst sie abfragt, also in den Einstellungen.

```bash
"/Applications/Agent Studio.app/Contents/Helpers/Pavi.app/Contents/MacOS/Pavi" --ask "Wie spät ist es?"
```

testet die Kette Claude → Sprachausgabe ganz ohne Mikrofon.

```bash
"/Applications/Agent Studio.app/Contents/Helpers/Pavi.app/Contents/MacOS/Pavi" --render-hud ~/Desktop/hud.png
```

rendert das HUD mit Beispieldaten als Bild. `Pavi --say "Text"` spricht mit der eingestellten Stimme, ohne Claude.

```bash
open -n -W "/Applications/Agent Studio.app/Contents/Helpers/Pavi.app" --args --play "California Gurls"
open -n -W "/Applications/Agent Studio.app/Contents/Helpers/Pavi.app" --args --ax-dump --press net.imput.helium
```

Der erste Befehl testet Suchen, Öffnen und Abspielen und protokolliert jeden Schritt. Der zweite listet die Knöpfe im Browserfenster und drückt Play/Pause.

```bash
open -n -W "/Applications/Agent Studio.app/Contents/Helpers/Pavi.app" --args --track-test 10 ~/Desktop/tracking.txt
```

misst 10 Sekunden lang die Kamera und die Handerkennung, während du die Hand ruhig vor die Kamera hältst. Gemessen werden Bildrate, Vision-Zeit, Erkennungsquote, Konfidenz sowie das Zittern roh und geglättet. Mit `open -n` läuft der Test mit Pavis eigener Kamera-Berechtigung.

- **Zeiger bewegt sich nicht, obwohl die Hand erkannt wird:** Die Bedienungshilfen-Berechtigung fehlt. Nach einem Neubauen musst du sie neu erteilen (siehe oben).
- **Weckwort wird nicht erkannt:** Unter *Systemeinstellungen → Tastatur → Diktat* muss Deutsch geladen sein. Alternativ trägst du eigene Weckwörter in den Einstellungen ein.
- **Klicks lösen zu leicht oder zu schwer aus:** Passe den Regler *Klick-Empfindlichkeit* an.
- **Stimme klingt blechern:** Pavi wählt automatisch die natürlichste installierte deutsche Stimme. Am besten klingen Apples neuronale **Siri-Stimmen** („Siri-Stimme 3“ weiblich, „Siri-Stimme 4“ männlich). macOS zeigt sie nur Apples eigenen Programmen. Deshalb startet Pavi im Hintergrund einen kleinen Helfer ([`Resources/pavi-voice.swift`](Resources/pavi-voice.swift)), der über Apples Swift-Interpreter läuft und mit diesen Stimmen spricht. Dafür müssen die Command Line Tools installiert sein. Fehlen sie oder fällt der Helfer aus, nimmt Pavi automatisch die nächstbeste Stimme. Danach kommen Premium-Stimmen wie Petra. Die einfachen Stimmen und die roboterhaften „Eloquence“-Stimmen (Shelley, Eddy, Grandpa …) kommen zuletzt. Unter *Einstellungen → Sprache → Stimme* kannst du die Stimme, das Sprechtempo und die Tonhöhe einstellen. Den Knopf zum Laden weiterer Stimmen findest du dort unter *Stimmen laden …*.
- **Andere Stimme gewünscht:** Wähle sie unter *Einstellungen → Sprache → Stimme* aus und probier sie mit „Stimme testen“.

## Plugins

Plugins bringen Pavi einer App bei, z. B. Blender. Solange die App vorne ist, gilt das Plugin:

- **Sprachbefehle**, die sofort laufen, ohne Claude: Tastenkürzel, Text tippen, Shell, AppleScript, URL oder Code an eine Brücke in der App. Platzhalter wie `{n}` fangen Wörter oder Zahlen („gehe zu Frame fünfundzwanzig“ → `25`).
- **Wissen für Claude**: wird an Claudes Anweisung angehängt, dazu zusätzlich erlaubte Werkzeuge und optional MCP-Server.
- **Andere Tasten für Gesten**, z. B. Zoom über den Ziffernblock statt ⌘+/⌘−.

Verwaltet werden sie unter *Einstellungen → Plugins*. Ein Plugin ist ein Ordner mit einer `plugin.json`. Eigene kommen nach `~/Library/Application Support/Pavi/Plugins/<name>/`; eins mit derselben `id` ersetzt ein mitgeliefertes.

```json
{
  "id": "meine-app", "name": "Meine App",
  "apps": ["com.example.app"],
  "claudeContext": "Der Nutzer arbeitet in Meine App …",
  "gestureKeys": { "zoomIn": "cmd+=", "zoomOut": "cmd+-" },
  "commands": [
    { "phrases": ["speichern"], "action": { "keys": "cmd+s" }, "reply": "Gespeichert" },
    { "phrases": ["exportiere als {name}"], "action": { "shell": "echo {name}" }, "speak": true, "reply": "Exportiert" }
  ]
}
```

Aktionen: `keys` (z. B. `cmd+shift+s`, `F12`, `num1`, `num+`, mehrere mit Leerzeichen), `text`, `shell` (mit `PAVI_PLUGIN_DIR`), `applescript`, `url`, `bridge` (an `bridgePort`). In Texten ersetzt Pavi `{pluginDir}` durch den Plugin-Ordner und `{paviCLI}` durch das Pavi-Programm.

### Blender

Das mitgelieferte Blender-Plugin ([`Resources/Plugins/blender`](Resources/Plugins/blender)) versteht unter anderem „rendern“, „speichern“, „rückgängig“, „Ansicht von oben/vorne/rechts“, „Kameraansicht“, „Würfel/Kugel/Kamera/Licht hinzufügen“, „Auswahl löschen“, „gehe zu Frame 25“, „Animation abspielen“, „Drahtgitter“, „Rendervorschau“ und „Cycles verwenden“. Die Zoom-Geste zoomt in Blender über den Ziffernblock. Alles andere („mach den Würfel rot und doppelt so groß“) erledigt Claude: Es schreibt dafür Python-Code und schickt ihn mit `Pavi --bridge 9876` an Blender.

Einmalig einrichten: In Blender *Einstellungen → Add-ons → ⌄ → Von Datei installieren …*, dann `pavi_bridge.py` aus dem Plugin-Ordner wählen (*Einstellungen → Plugins → Im Finder zeigen*) und „Pavi Bridge“ aktivieren. Das Add-on hört nur auf `127.0.0.1:9876`, ist also nicht aus dem Netzwerk erreichbar. Es führt aber jeden Python-Code aus, den ein Programm auf deinem Mac schickt. Schalte es aus, wenn du das nicht willst. Ohne Add-on funktionieren nur Rendern, Speichern, Rückgängig und der Zoom.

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
  HandSmoother.swift    Glättung der Fingergelenke, Überbrückung kurzer Aussetzer
  VoiceLogic.swift      Weckwort, lokale Befehle, Claude-Stream-Parser, Text fürs Vorlesen
  Plugins.swift         Plugin-Format, Zuordnung der Sprachbefehle, Tastenkürzel
Sources/Pavi/         macOS-App
  HandTracker.swift     Kamera + Vision
  SystemInput.swift     CGEvent: Maus, Scrollen, Tasten, Text
  GestureController.swift
  SpeechIO.swift        Spracherkennung + Sprachausgabe
  VoiceAssistant.swift  Ablauf des Assistenten, App-Suche
  ClaudeRunner.swift    claude -p im Hintergrund (stream-json, --resume)
  PluginManager.swift   Plugins laden, App im Vordergrund, Befehle ausführen, Brücke
  HUD.swift             HUD (Design, Kamera, Skelett, Pavi-Kugel)
  Island.swift          Dynamic Island am Notch
  SettingsView.swift, Permissions.swift, AppDelegate.swift
Resources/Plugins/    mitgelieferte Plugins (Blender + Add-on)
```

Gebaut wird in `~/Library/Caches/pavi-build`. Der Projektordner liegt in iCloud, und iCloud hängt Dateiattributen an, die die Code-Signatur stören.
