# FlowIQ

Diktat, Call- und Raumaufnahme mit Live-Mitschrift für macOS. Eine kleine App in der Menüleiste, ohne Konto; die
Erkennung und die Sprechertrennung laufen auf dem Mac. Einziges fremdes Stück ist der Offline-Teil von FluidAudio
für die Sprecher, eingebunden ohne Netz-Code (`Vendor/FluidAudio`).

- **Diktat:** Fn halten, sprechen, loslassen: der Text steht im gerade aktiven Textfeld.
- **Call und Raum:** Aufnahme per Kurzbefehl, die Mitschrift wächst live als Markdown-Datei mit.
- **Geräte-Import:** Aufnahmen von einem angesteckten Diktiergerät werden kopiert, geprüft und transkribiert.
- **Sprecher:** nach dem Stopp trennt FlowIQ die Gegenseite eines Calls und Gerätedateien in „Sprecher 1, 2, …“,
  auf dem Mac, ohne Cloud.
- **Lernendes Wörterbuch:** Eigennamen einmal bestätigen oder korrigieren, danach schreibt FlowIQ sie richtig.

## Voraussetzungen

- macOS 26.0 oder neuer (`Package.swift`, `LSMinimumSystemVersion`).
- Volles Xcode (nicht nur die Kommandozeilenwerkzeuge) mit Swift ab 6.2, also Xcode 26 oder neuer. Geprüft ist der
  Stand mit Xcode 27.2 (Swift 6.4.2), ältere Fassungen sind ungeprüft: Warnungen gelten als Fehler, ein anderer
  Compiler kann deshalb den Bau abbrechen. Es gibt kein Xcode-Projekt, nur das Swift-Paket.
- Git. Das Repo wird geklont, nicht als ZIP geladen: Bau und Prüfung brauchen den Ordner `.git`.
- Kein Apple-Entwicklerkonto nötig. Mit einer Signatur ist der Alltag aber bequemer, siehe unten.

### Prüfen vor dem ersten Bau

```bash
sw_vers -productVersion   # 26 oder neuer
xcode-select -p           # muss auf .../Xcode.app/Contents/Developer zeigen
swift --version           # 6.2 oder neuer
```

Zeigt `xcode-select -p` auf `CommandLineTools`: `sudo xcode-select -s /Applications/Xcode.app`. Meldet `swift` eine
offene Lizenz: `sudo xcodebuild -license accept`. `scripts/bundle.sh` prüft dieselben Punkte selbst
(`scripts/vorpruefung.sh`) und bricht mit einer Zeile Lösung ab, bevor es baut.

## Bauen und installieren

1. Klonen und in den Ordner wechseln: `git clone https://github.com/parabllm/flowiq && cd flowiq`
2. Bauen: `scripts/bundle.sh prod` erzeugt `build/FlowIQ.app`. Der erste Bau dauert einige Minuten und lädt einmal
   das Sprechermodell (21 MB, von Hugging Face, jede Datei per SHA-256 geprüft, `scripts/sprechermodell.sh`).
   Ohne Netz baut er trotzdem, nur ohne Sprecher auf dem Mac.
3. Installieren: `scripts/install.sh prod` kopiert die App nach `~/Applications/FlowIQ.app`.
4. Starten: nur die installierte Kopie, per Doppelklick im Finder oder `open ~/Applications/FlowIQ.app`.

**Nie `build/FlowIQ.app` starten und nur eine Kopie behalten.** `build/` ist nur die Ablage des Baus. Zwei Kopien
(zusätzlich etwa in `/Applications`) bekommen in Datenschutz und Anmeldeobjekten je eigene Einträge, und es ist
unklar, welche gerade läuft. FlowIQ meldet beides: im Menü "Läuft aus dem Bau-Ordner, nicht installiert", in
"Einrichten" die Zeile "Weitere Kopie" mit "Im Finder zeigen". Gelöscht wird eine Kopie nur von Hand.

Nach einer Änderung am Code: App über ihr Menü beenden, dann Schritte 2 bis 4 erneut. `bundle.sh` baut nur,
`install.sh` kopiert nur; keines der beiden startet oder beendet etwas. `bundle.sh` bricht ab, solange die App läuft,
wenn die schnelle Prüfung (`scripts/check.sh --static`) rot ist oder der Mac stark ausgelastet ist.

**Bau im Terminal laufen lassen.** Beim Signieren fragt macOS einmal nach dem Passwort des Schlüsselbunds. Läuft
der Bau unsichtbar aus einem KI-Assistenten, sieht niemand das Fenster und der Bau scheint zu hängen.

**Ohne Signatur (geht sofort):** Findet `bundle.sh` keine Apple-Development-Identität im Schlüsselbund, signiert es
lokal (ad hoc) und sagt das am Ende. macOS vergibt die vier Rechte dann je Bau: nach jedem Neubau müssen Mikrofon,
Bedienungshilfen, Eingabeüberwachung und Bildschirmaufnahme neu erlaubt werden. Der alte Eintrag "FlowIQ" in
Systemeinstellungen > Datenschutz & Sicherheit sieht dabei weiter eingeschaltet aus, gilt aber nicht mehr: ihn
mit "−" entfernen, dann in "Einrichten" neu erlauben.

**Mit Signatur (empfohlen, kostenlos):** In Xcode unter Einstellungen > Accounts eine Apple-ID eintragen und dort
ein Zertifikat "Apple Development" anlegen. Der nächste Lauf von `bundle.sh` findet es von selbst, merkt es sich in
`local/signing.env` und signiert damit; die Rechte bleiben dann über Neubauten erhalten. Die Zeile `CONFIRMED=yes`
in dieser Datei schaltet den Hinweis auf die Bestätigung ab. Liegen mehrere Zertifikate im Schlüsselbund, nimmt
`bundle.sh` das erste und bleibt dabei: welches gilt, steht in `local/signing.env`. Ein Wechsel braucht dort die
neue `SIGN_ID` und einmal `scripts/bundle.sh prod --neue-referenz`; danach fragt macOS die Rechte neu ab.

Es gibt zwei Profile. `prod` ist die App für den Alltag. `dev` (`scripts/bundle.sh dev`, "FlowIQ Dev") läuft
daneben mit eigenem Datenordner und eigenen Tasten und trägt sich nie in den Autostart ein: gut zum Ausprobieren.

### Wenn es klemmt

| Meldung | Was hilft |
|---|---|
| `vorprüfung: kein Git-Klon` | Das Repo mit `git clone` holen, nicht als ZIP. |
| `vorprüfung: gewählt sind nur die Kommandozeilenwerkzeuge` | Xcode installieren, dann `sudo xcode-select -s /Applications/Xcode.app`. |
| `vorprüfung: swift --version antwortet nicht` | `sudo xcodebuild -license accept`, dann erneut bauen. |
| `vorprüfung: Swift ..., FlowIQ braucht Swift 6.2` | Xcode aktualisieren (26 oder neuer). |
| `Hinweis: Xcode ... ist eine ungeprüfte Fassung` | Kein Abbruch. Scheitert der Bau an Warnungen, ein neueres Xcode nehmen. |
| `bundle: FlowIQ läuft noch (PID, Pfad)` | Die genannte Kopie über ihr Menü beenden. Der Pfad zeigt, welche läuft. |
| `bundle: 1-Minuten-Last ...` | Warten, bis der Mac weniger zu tun hat. |
| `bundle: check.sh --static ist rot` | Die Ausgabe darüber nennt die Stelle (Datenschutz, Zeilenbudget, Verbote). |
| `bundle: Designated Requirement weicht ... ab` | Die Signatur hat gewechselt: `local/signing.env` prüfen, bewusst mit `--neue-referenz` bauen. |
| `bundle: Identität aus local/signing.env fehlt im Schlüsselbund` | Zertifikat in Xcode neu anlegen und `SIGN_ID` anpassen, oder `FLOWIQ_SIGN=adhoc scripts/bundle.sh prod`. |
| `install: build/FlowIQ.app fehlt` | Erst `scripts/bundle.sh prod`. |
| `Achtung: zweite Kopie gefunden` | Eine der beiden Kopien im Finder löschen, `~/Applications/FlowIQ.app` behalten. |
| Fn reagiert nach einem Neubau nicht | Ohne Signatur: alten Eintrag in Datenschutz & Sicherheit mit "−" entfernen, neu erlauben, App neu starten. |
| "Sprachmodell Deutsch fehlt" | In "Einrichten" oder im Menü "Sprachmodell laden", siehe unten. |

## Erster Start: vier Rechte und das Sprachmodell

Beim ersten Start öffnet sich "Einrichten", später über die Warnzeile "Einrichten …" im Menü. Jedes Recht hat
genau einen Zweck:

| Recht | Wozu |
|---|---|
| Mikrofon | Diktat, Call und Raum aufnehmen. |
| Bedienungshilfen | Den erkannten Text in das aktive Feld einfügen. |
| Eingabeüberwachung | Fn und die Kurzbefehle erkennen; Tastatureingaben werden nicht gespeichert. |
| Bildschirmaufnahme | Nur für Calls: den Ton der Gegenseite aufnehmen. Es entsteht kein Bild vom Bildschirm. |

Nach manchen Rechten verlangt macOS einen Neustart der App; "Einrichten" zeigt das an.

Unter den vier Rechten steht die Zeile "Sprachmodell Deutsch". macOS bringt das Modell für die Erkennung nicht
mit: ein Klick auf "Laden" holt es einmalig, ein Balken zeigt den Fortschritt, am Ende steht ein Haken. Ohne das
Modell erkennt FlowIQ kein Diktat. Fehlt es später, steht im Menü "Sprachmodell Deutsch fehlt" mit dem Schritt
"Sprachmodell laden"; ein Diktat, das daran scheitert, sagt das und behält den Ton.

Danach der erste Test: in ein Textfeld klicken (etwa in Notizen), Fn halten, einen Satz sprechen, loslassen. Der
Satz steht im Feld. Der Schalter "Bei Anmeldung starten" in "Einrichten" trägt nur die installierte Kopie ein.

## Tasten

| Taste | Wirkung |
|---|---|
| Fn halten | Diktat, solange die Taste gehalten wird |
| Fn Fn | freihändig diktieren, bis Fn noch einmal gedrückt wird |
| ⌘⌥U | Call-Aufnahme starten und stoppen |
| ⌘⌥R | Raum-Aufnahme starten und stoppen |
| E dazu (⌘⌥U oder ⌘⌥R mit E) | dieselbe Aufnahme auf Englisch |
| ⌘⌥K | letztes Diktat korrigieren |

In "FlowIQ Dev" ist die Diktiertaste die rechte ⌥-Taste, die Kurzbefehle tragen zusätzlich ⌃.

## Schlüssel für Cloud-Dienste (optional)

Ohne Schlüssel läuft alles lokal mit der Spracherkennung von macOS. Wer eine genauere Fassung will, trägt in den
Einstellungen der App (Menü "Live und genauere Fassung" > "Schlüssel und Dienst …") einen Schlüssel für ElevenLabs
oder OpenRouter ein. Der Schlüssel liegt nur im Schlüsselbund
des Macs, nie in einer Datei und nie im Repo.

## Wo die Daten liegen

- `~/Library/Application Support/FlowIQ/` (Dev: `FlowIQ-Dev/`): Einstellungen, Diktate mit Audio (`diktate/`),
  Wörterbuch (`lexikon/`), Protokoll (`protokoll/`), laufende Aufnahmen (`laufend/`).
- Mitschriften und fertige Aufnahmen: der in den Einstellungen gewählte Ordner, sonst `~/Documents/FlowIQ/`.
- `/tmp/flowiq-live.md`: Verweis auf die gerade wachsende Mitschrift.

## Datenschutz

Ohne Schlüssel verlässt nichts den Mac: Aufnahme, Erkennung, Wörterbuch und Ablage bleiben lokal. Erst mit
eingetragenem Schlüssel und eingeschalteter genauerer Fassung oder Live-Erkennung über ElevenLabs geht der Ton der
betreffenden Aufnahme an den gewählten Dienst. Der gesamte Netz-Code liegt im Modul `FlowIQCloud`; `check.sh`
lehnt Netzaufrufe an jeder anderen Stelle ab.
Was je Modus wann an welchen Dienst geht, welche Namen als Hilfe mitgehen und wie die Monatsgrenze zählt:
`docs/DATENWEGE.md`.

## Entwickeln

```bash
git config core.hooksPath .githooks   # einmal: Datenschutz-Prüfung bei Commit und Push
scripts/check.sh                      # alles: Datenschutz, Zeilenbudget, Verbote, Bau ohne Warnungen, Tests
scripts/check.sh --static             # nur die schnellen Prüfungen ohne Bau
scripts/zeilenbudget.sh               # Zeilen je Modul gegen budget.tsv
```

Swift 6 Sprachmodus, Warnungen sind Fehler. `check.sh` ist rot bei jedem Treffer und wenn weniger Tests laufen, als
`pruefgrenzen.tsv` verlangt. Das Zeilenbudget (`budget.tsv`) begrenzt jedes Modul und die Summe: wächst ein Modul
über seine Grenze, wird gekürzt oder gestrichen, nicht die Grenze verschoben.

| Modul | Inhalt |
|---|---|
| `FlowIQCore` | Profile, Pfade, Einstellungen, Schreibhülle `SafeFS` (einziger Ort für Schreibzugriffe) |
| `FlowIQLog` | Protokoll als NDJSON, Messung von RAM und CPU |
| `FlowIQInput` | Fn-Abgriff, Gesten (halten, doppelt tippen), Kurzbefehle |
| `FlowIQAudio` | Mikrofon und Desktop-Ton, Gerätewahl, Puffer |
| `FlowIQRecording` | AAC-Dateien schreiben, Rettung nach Absturz, Call- und Raum-Sitzung |
| `FlowIQSpeech` | lokale Erkennung für Diktat, Datei und Live-Mitschrift |
| `FlowIQText` | Textstufe: Wörterbuch, Namensregeln, Lernen aus Korrekturen (rein, ohne Oberfläche) |
| `FlowIQInsert` | Einfügen ins aktive Feld, Zwischenablage sichern und zurückgeben |
| `FlowIQStore` | Ablage: Mitschriften, Diktat-Journal, Wörterbuch-Datei, Nachlauf-Warteschlange |
| `FlowIQCloud` | einziges Netzmodul: ElevenLabs, OpenRouter, Schlüsselbund, Verbrauch |
| `FlowIQDevices` | Import von Diktiergeräten |
| `FlowIQSpeakers` | Sprecher auf dem Mac nach dem Stopp, über den eingebundenen Teil von FluidAudio |
| `FlowIQ` | die App: Menü, Pille, Fenster, Einrichten, `Theme/` mit allen Farben und Maßen |
| `flowiq-tool` | Kommandozeilen-Werkzeug für Auswertungen |

Tests liegen unter `Tests/`, die vor dem Code geschriebenen Abnahmetests unter `abnahme-tests/`. Mehr dazu:
`docs/ARCHITEKTUR.md` (Aufbau und Entscheidungen), `docs/ABNAHME.md` (prüfbare Anforderungen),
`docs/LEXIKON-KONZEPT.md` (Wörterbuch), `docs/PRUEFLISTE.md` (Dateiformat "Mit Claude prüfen"),
`docs/ENTSTEHUNG.md` (Bauverlauf). Schrift: DM Sans unter `Resources/Fonts/`, SIL Open Font License 1.1.

## Anpassen mit einem KI-Assistenten

Das Repo ist dafür gebaut, mit einem KI-Assistenten (Claude Code oder ähnliche) verändert zu werden. Die Regeln
dafür stehen in `AGENTS.md`: `check.sh` grün vor jedem Commit, Zeilenbudget halten, Tests nicht aufweichen, Aussehen
nicht ungefragt ändern, nichts Privates committen. Eigene Zusatzregeln gehören in `local/AGENTS-privat.md`, eigene
Namen, die nie ins Repo dürfen, zeilenweise in `local/datenschutz-muster.txt`. Der Ordner `local/` ist privat, per
`.gitignore` ausgeschlossen und wird beim ersten Bau angelegt. In den Dokumenten heißt die App, die FlowIQ ablöst,
"die Vorgänger-App"; im Code trägt sie den Namen Panotti.

Weitergeben ohne Historie: `scripts/weitergabe.sh [zielordner]` legt einen sauberen Abzug des letzten Commits mit
einem einzigen neutralen Commit an und prüft ihn auf private Daten.

## Fremde Teile und Lizenzen

- **FluidAudio 0.18.3** (Fluid Inference, Apache-2.0), nur der Offline-Teil der Sprechertrennung, mit fastcluster
  (BSD-2) und VBx (Apache-2.0): `Vendor/FluidAudio`, Lizenzen dort unter `Sources/FluidAudio/`. Übernommen in der
  Fassung von Talkie (Jann Allenberger und Lars Blum, MIT, `Vendor/FluidAudio/TALKIE-LICENSE`), die den Download-
  und Netz-Code entfernt hat; Herkunft und Änderungen in `Vendor/FluidAudio/Sources/FluidAudio/VENDORED.md`.
- **Sprechermodell** pyannote speaker-diarization community-1, CoreML-Fassung von Fluid Inference (CC-BY-4.0):
  nicht im Repo, `scripts/sprechermodell.sh` lädt es beim Bauen; Lizenz und Hinweis liegen mit im Modellordner.
  Namensnennung: pyannote (Hervé Bredin u. a.), WeSpeaker, BUT Speech@FIT (VBx), umgewandelt nach CoreML von Fluid
  Inference, Lizenz https://creativecommons.org/licenses/by/4.0/.
- **DM Sans** (SIL Open Font License 1.1): `Resources/Fonts/`.
