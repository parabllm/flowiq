# Was passiert mit meinen Daten (FlowIQ, Stand v1.3, 29.11.2026)

Diese Seite sagt je Modus, was auf dem Mac bleibt, was wann an welchen Dienst geht, wo es gespeichert wird und wie es
gezählt wird. Belegt aus dem Code (Datei:Zeile unter `Sources/`, Stand Zweig `v1.3`). Ohne eingetragenen Schlüssel
verlässt kein Ton den Mac.

## Grundregeln

- Erkannt wird immer zuerst auf dem Mac, mit Apples Spracherkennung `SpeechTranscriber`
  (`FlowIQSpeech/FileTranscriber.swift`, `AppleDictation.swift`, `AppleLive.swift`).
- Netz gibt es nur im Modul `FlowIQCloud`; `scripts/check.sh` lehnt Netzaufrufe an jeder anderen Stelle ab.
- Jede Verbindung fragt vorher `CloudPolicy.allows` (`FlowIQCloud/CloudPolicy.swift`): Schlüssel da und Schalter des
  Modus an. Ausnahme: ein Klick mit eigener Dienstwahl („Mit ElevenLabs neu erkennen“, „Genauere Fassung nur diesmal
  über …“) sendet auch bei ausgeschaltetem Schalter, nie ohne Schlüssel.
- Schlüssel liegen nur im Schlüsselbund des Macs (`FlowIQCloud/Keys.swift`), nie in einer Datei.
- Die Testfassung „FlowIQ Dev“ sendet nur mit dem eigenen Schalter „Testversion“.

## Je Modus

| Modus | Erkenner auf dem Mac | Cloud live | Cloud danach | Was genau geht hinaus | Gespeichert | Zählung |
|---|---|---|---|---|---|---|
| Diktat (Fn) | Apple, Deutsch | nie | nur mit Schalter „Diktat“ und Schlüssel, nach dem Einfügen | die ganze Diktat-Tondatei, Sprache, bis 100 bestätigte Namen aus dem Wörterbuch. Das Ergebnis ändert den eingefügten Text nicht, es liefert nur Wortvorschläge | Datenordner `diktate/`, Ergebnis `nachlauf/diktat-nachlauf.jsonl` | Dauer des Diktats |
| Call (⌘⌥U) | Apple, je Spur (Mikrofon, Ton der Gegenseite) | nur mit „Live über ElevenLabs“: je Spur ein Datenstrom, bis 50 Namen (in der Adresszeile der Verbindung), beim ersten Paket bis 50 Zeichen schon erkannter Text | mit Schalter „Call“ und Schlüssel nach dem Stopp, über eine Warteschlange | beide Spurdateien ganz, die Gegenseite mit Sprechertrennung, bis 300 Namen, Sprache | Mitschrift `<Ablage>/JJJJ-MM-TT-HHMM-call.md`, Ton `<Ablage>/audio/`, alte Fassung `fassungen/` im Datenordner | je Spur und je Weg: 30 Minuten Call mit Live und Fassung danach zählen 120 Minuten |
| Raum (⌘⌥R) | Apple, eine Spur | wie Call, ohne Sprechertrennung | wie Call, Sprechertrennung bis 8 Sprecher | Mikrofondatei, bis 300 Namen | `…-raum.md` | Dauer |
| Diktiergerät | Apple, ganze Datei nach dem Einstecken | nie | mit Schalter „Geräte“ und Schlüssel nach dem Import | Gerätedatei, Sprechertrennung, bis 300 Namen | Kopie in `<Ablage>/audio/`, Mitschrift `…-raum-<gerät>-….md` | Dauer |

## Dienste und Modelle

| Dienst | Adresse | Modell | Wann |
|---|---|---|---|
| ElevenLabs live | `wss://api.elevenlabs.io/v1/speech-to-text/realtime` | `scribe_v3_live` | Call und Raum mit „Live über ElevenLabs“ |
| ElevenLabs danach | `api.elevenlabs.io` | `scribe_v3` | Fassung nach dem Stopp, Diktat-Nachlauf |
| OpenRouter danach | `https://openrouter.ai/api/v1/audio/transcriptions` | gewählt, Vorgabe `elevenlabs/scribe-v2` | statt oder nach ElevenLabs („Fassung über“) |

- **Automatisch:** erst ElevenLabs; bei leerem Kontingent, fehlendem oder abgelehntem Schlüssel, zu vielen Anfragen
  oder Serverfehler OpenRouter. Bei leerem Kontingent bleibt es bis zum nächsten Tag bei OpenRouter.
- **OpenRouter** bekommt jede Spur in Stücken zu 10 Minuten (plus 10 s Überlappung) und die Angabe
  `data_collection: deny` (keine Daten zum Training), höchstens 100 Namen.
- **Wie lange ein Dienst Daten behält,** regelt der Vertrag mit dem Dienst, nicht FlowIQ. Für ElevenLabs schickt
  FlowIQ keine eigene Angabe dazu.

## Sprecher auf dem Mac (seit v1.3)

- Nach dem Stopp eines Calls trennt FlowIQ die Spur der Gegenseite auf dem Mac in Sprecher, nach dem Import einer
  Gerätedatei die ganze Datei. Die Zeilen heißen dann „Gegenseite (Sprecher 1)“ oder „Sprecher 1“, „Sprecher 2“.
  Das eigene Mikrofon im Call bleibt beim eigenen Namen. Raum (Mac-Mikrofon) bleibt ein Sprecher: dort war die
  Trennung gemessen nicht besser.
- Nichts davon verlässt den Mac, nichts wird gezählt. Kommt später die Cloud-Fassung, ersetzt sie die Datei wie
  bisher; eine schon fertige Cloud-Fassung wird nie umbenannt.
- Gemessen an eigenen Aufnahmen gegen die Sprecher der ElevenLabs-Fassung (Anteil falsch zugeordneter Sprechzeit):
  Diktiergerät 33,6 % auf 14,5 %, Call-Gegenseite 32,4 % auf 15,0 %. Rechenzeit etwa 1 s je 5 Minuten Ton.
- Code: `FlowIQSpeakers/LocalSpeakers.swift` (Rechnen), `FlowIQStore/SpeakerLabels.swift` (Zeilen umbenennen).

## Modelle

| Modell | Wozu | Größe | Lizenz | Woher |
|---|---|---|---|---|
| Apple `SpeechTranscriber` Deutsch und Englisch | jede Erkennung auf dem Mac | von macOS verwaltet | Teil von macOS | macOS lädt es auf Klick „Laden“ in „Einrichten“ |
| pyannote speaker-diarization community-1, CoreML-Fassung von Fluid Inference | Sprecher auf dem Mac | 21 MB, 23 Dateien | CC-BY-4.0 | beim Bauen einmal von Hugging Face (`scripts/sprechermodell.sh`, feste Revision, jede Datei per SHA-256 geprüft), dann im App-Bündel; die App selbst lädt nie |
| FluidAudio 0.18.3, nur der Offline-Teil der Sprechertrennung | Rechenweg zum Modell | rund 8.600 Zeilen Swift, 2.000 C++ | Apache-2.0 (mit fastcluster BSD-2, VBx Apache-2.0) | eingebunden unter `Vendor/FluidAudio`, ohne jeden Netz-Code, über Talkie (MIT) |
| ElevenLabs `scribe_v3_live`, `scribe_v3` | Cloud live und danach | Dienst | Vertrag mit ElevenLabs | nur mit Schlüssel und Schalter |
| OpenRouter, gewähltes Modell | Cloud danach | Dienst | Vertrag mit OpenRouter | nur mit Schlüssel und Schalter |

## Monatsgrenze

- Gezählt werden Audio-Minuten an Dienste, je Spur und je Weg (live und danach getrennt), alle Modi zusammen
  (`FlowIQCloud/Usage.swift`). Das ist eine Schätzung, keine Abrechnung des Dienstes.
- Ist die Grenze erreicht: live schreibt Apple weiter, Fassungen danach warten. Im neuen Monat laufen sie ohne Klick.
- Das Menü sagt dann „Monatsgrenze … erreicht“ (seit v1.3, vorher fälschlich „Schlüssel fehlt oder abgelehnt“).

## Auf dem Mac gespeichert

| Was | Wo |
|---|---|
| Einstellungen | `~/Library/Application Support/FlowIQ/settings.json` |
| Diktate mit Ton | `…/FlowIQ/diktate/` (Verlauf behalten: immer, 90 oder 30 Tage) |
| Wörterbuch | `…/FlowIQ/lexikon/` |
| Warteschlange und Verbrauch | `…/FlowIQ/nachlauf/`, `…/FlowIQ/cloud/verbrauch.json` |
| alte Fassungen vor dem Ersetzen | `…/FlowIQ/fassungen/` |
| laufende Aufnahmen | `…/FlowIQ/laufend/` |
| Mitschriften und Ton fertiger Aufnahmen | Ablageordner, Vorgabe `~/Documents/FlowIQ/` |

## Rechte

| Recht | Wozu | Was FlowIQ damit nicht tut |
|---|---|---|
| Mikrofon | Diktat, Call und Raum aufnehmen | nichts aufnehmen, solange keine Taste gedrückt ist |
| Bedienungshilfen | Text ins aktive Feld einfügen | keine Inhalte anderer Apps sammeln |
| Eingabeüberwachung | Fn und die Kurzbefehle erkennen | keine Tastatureingaben speichern |
| Bildschirmaufnahme | nur für Calls: Ton der Gegenseite | kein Bild vom Bildschirm |

Sieht ein Recht in den Systemeinstellungen eingeschaltet aus, wirkt aber nicht (nach einem Neubau ohne Signatur):
den Eintrag dort mit „−“ entfernen und in „Einrichten“ neu erlauben.
