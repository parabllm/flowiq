# Was passiert mit meinen Daten (FlowIQ, Stand v1.3.1, 01.12.2026)

Diese Seite sagt je Modus, was auf dem Mac bleibt, was wann an welchen Dienst geht, wo es gespeichert wird und wie es
gezählt wird. Belegt aus dem Code (Datei:Zeile unter `Sources/`, Stand Zweig `v1.3.1`). Ohne eingetragenen Schlüssel
verlässt kein Ton den Mac.

## Grundregeln

- Erkannt wird immer zuerst auf dem Mac, mit Apples Spracherkennung `SpeechTranscriber`
  (`FlowIQSpeech/FileTranscriber.swift`, `AppleDictation.swift`, `AppleLive.swift`).
- Netz gibt es nur im Modul `FlowIQCloud`; `scripts/check.sh` lehnt Netzaufrufe an jeder anderen Stelle ab.
- Jede Verbindung fragt vorher `CloudPolicy.allows` (`FlowIQCloud/CloudPolicy.swift`): Schlüssel da und Stufe des
  Modus lässt sie zu. Ausnahme: ein Klick mit eigener Dienstwahl („Mit ElevenLabs neu erkennen“, „Genauere Fassung
  nur diesmal über …“) sendet auch bei ausgeschalteter Stufe, nie ohne Schlüssel.
- Schlüssel liegen nur im Schlüsselbund des Macs (`FlowIQCloud/Keys.swift`), nie in einer Datei.
- Die Testfassung „FlowIQ Dev“ sendet nur mit dem eigenen Schalter „Testversion“.

## Drei Stufen je Modus (v1.3.1)

Seit v1.3.1 hat die „Cloud-Fassung danach“ je Modus drei Stufen (`Sources/FlowIQCore/Modes.swift`, `PostLevel`):

| Stufe | Was sie heißt |
|---|---|
| `nie` | Die Aufnahme bleibt auf dem Mac; nichts wird hochgeladen. Vorgabe für Diktat. |
| `nur markierte` | Nur eine ausdrücklich markierte Aufnahme geht. Vorgabe für Call, Raum und Geräte. |
| `immer` | Jede Aufnahme geht nach dem Stopp. Nie für Diktat. |

- **Markieren während der Aufnahme:** im Menü je laufender Aufnahme „Diese Aufnahme genau (Cloud)“ (`StatusMenu`,
  `MenuAction.markCloud`, `Recorder.markCloud`).
- **Markieren danach:** die Schaltfläche „Genauere Fassung starten“ in der Liste „Aufnahmen“
  (`RecordingsPane`, `Aftercare.postNow`).
- Die Marke steht in der Kopfzeile als `cloud: markiert` (gegangen bzw. wartet) oder `cloud: aus` (auf dem Mac
  geblieben); sie wird beim Stopp verbraucht.
- Ohne Marke wird nichts in die Warteschlange gelegt (`Aftercare.finish`, `Aftercare.runs`).

## Kein Nachholen ohne Klick (v1.3.1)

- Ist die Monatsgrenze erreicht, wird ein Auftrag `angehalten` (`Aftercare.attempt`). Er wartet **auch im neuen
  Monat** auf einen Klick; kein Zeitgeber, kein App-Start und kein „Netz zurück“ startet ihn von selbst
  (`Aftercare.nextDue` prüft `held`, `PostQueue.release` löscht `held` nur beim Klick).
- Der Klick ist der Menüpunkt „Alle angehaltenen starten“ (`MenuAction.startHeld`, alle angehaltenen) oder
  „Erneut versuchen“ an einer Zeile der Liste „Aufnahmen“ (`Aftercare.start`, nur diese eine Aufnahme). „Jetzt
  versuchen“ am Hinweis wiederholt nur pausierte Aufträge, nie angehaltene.

## Ein Call als eine Spur (v1.3.1)

- Der Nachlauf eines Calls mischt Mikrofon und Gegenseite zu einer Mono-Datei und schickt sie einmal
  (`Aftercare.audio`, `FlowIQRecording/TrackMix.swift`). Sie zählt einmal, nicht je Spur
  (`Aftercare.count` mit `mixed`).
- Die gemischte Datei entsteht nur für das Hochladen und wird nach jedem Versuch gelöscht (`Aftercare.drop`).
- Eigene Zeilen bleiben dem Besitzer zugeordnet: ihre Zeit wird mit den Zeilen der Mikrofonspur verglichen, wie es
  die lokale Sprechertrennung schon tut (`FlowIQStore/SpeakerLabels.swift`, `ownSegments`).

## Kein doppelter Verbrauch mit Live-Cloud (v1.3.1)

- Lief eine Aufnahme live über ElevenLabs, wird sie nach dem Stopp **nicht** noch einmal automatisch geschickt, auch
  nicht bei Stufe `immer`; nur ein Klick schickt sie. Der Stopp erkennt das an der Live-Quelle der Aufnahme
  (`LiveMeta.source == .elevenLabsRealtime`, also die beim Start gewählte Quelle) und an der live gesendeten
  Tondauer (`cloudLiveSeconds`, siehe `Aftercare.finish`). In beiden Fällen wird die Datei ohne Nachlauf
  `final-lokal` mit `cloud: aus`.
- Wurde sie während der Aufnahme markiert („Diese Aufnahme genau (Cloud)“), geht sie: die Marke ist der Klick.
- Sonst geschickt nur auf Klick: „Genauere Fassung starten“ beziehungsweise „Neu mit ElevenLabs“ in der Liste
  „Aufnahmen“ (`Aftercare.postNow`).

## Je Modus

| Modus | Erkenner auf dem Mac | Cloud live | Cloud danach (Stufen) | Was genau geht hinaus | Gespeichert | Zählung |
|---|---|---|---|---|---|---|
| Diktat (Fn) | Apple, Deutsch | nie | `nie` oder `immer`, nach dem Einfügen | die ganze Diktat-Tondatei, Sprache, bis 100 bestätigte Namen aus dem Wörterbuch. Das Ergebnis ändert den eingefügten Text nicht, es liefert nur Wortvorschläge | Datenordner `diktate/`, Ergebnis `nachlauf/diktat-nachlauf.jsonl` | Dauer des Diktats |
| Call (⌘⌥U) | Apple, je Spur (Mikrofon, Ton der Gegenseite) | nur mit „Live über ElevenLabs“: je Spur ein Datenstrom, bis 50 Namen (in der Adresszeile der Verbindung), beim ersten Paket bis 50 Zeichen schon erkannter Text | `nie`, `nur markierte` oder `immer`, nach dem Stopp, über eine Warteschlange | beide Spuren als eine gemischte Mono-Datei, die Gegenseite mit Sprechertrennung, bis 300 Namen, Sprache | Mitschrift `<Ablage>/JJJJ-MM-TT-HHMM-call.md`, Ton `<Ablage>/audio/`, alte Fassung `fassungen/` im Datenordner | die gemischte Spur einmal; live je Spur getrennt |
| Raum (⌘⌥R) | Apple, eine Spur | wie Call, ohne Sprechertrennung | wie Call, Sprechertrennung bis 8 Sprecher | Mikrofondatei, bis 300 Namen | `…-raum.md` | Dauer |
| Diktiergerät | Apple, ganze Datei nach dem Einstecken | nie | `nie`, `nur markierte` oder `immer`, nach dem Import | Gerätedatei, Sprechertrennung, bis 300 Namen | Kopie in `<Ablage>/audio/`, Mitschrift `…-raum-<gerät>-….md` | Dauer |

Eine Aufnahme, die live über ElevenLabs lief, geht nach dem Stopp nie von selbst noch einmal hinaus, auch nicht bei
Stufe `immer` (siehe oben).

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
- Beim Nachlauf eines Calls als eine gemischte Spur bleiben die eigenen Zeilen dem Besitzer zugeordnet: ihre Zeit
  wird mit den Zeilen der Mikrofonspur verglichen (v1.3.1).
- Code: `FlowIQSpeakers/LocalSpeakers.swift` (Rechnen), `FlowIQStore/SpeakerLabels.swift` (Zeilen umbenennen).

## Modelle

| Modell | Wozu | Größe | Lizenz | Woher |
|---|---|---|---|---|
| Apple `SpeechTranscriber` Deutsch und Englisch | jede Erkennung auf dem Mac | von macOS verwaltet | Teil von macOS | macOS lädt es auf Klick „Laden“ in „Einrichten“ |
| pyannote speaker-diarization community-1, CoreML-Fassung von Fluid Inference | Sprecher auf dem Mac | 21 MB, 23 Dateien | CC-BY-4.0 | beim Bauen einmal von Hugging Face (`scripts/sprechermodell.sh`, feste Revision, jede Datei per SHA-256 geprüft), dann im App-Bündel; die App selbst lädt nie |
| FluidAudio 0.18.3, nur der Offline-Teil der Sprechertrennung | Rechenweg zum Modell | rund 8.600 Zeilen Swift, 2.000 C++ | Apache-2.0 (mit fastcluster BSD-2, VBx Apache-2.0) | eingebunden unter `Vendor/FluidAudio`, ohne jeden Netz-Code, über Talkie (MIT) |
| ElevenLabs `scribe_v3_live`, `scribe_v3` | Cloud live und danach | Dienst | Vertrag mit ElevenLabs | nur mit Schlüssel und Stufe |
| OpenRouter, gewähltes Modell | Cloud danach | Dienst | Vertrag mit OpenRouter | nur mit Schlüssel und Stufe |

## Monatsgrenze und Verbrauch sichtbar (v1.3.1)

- Gezählt werden Audio-Minuten an Dienste, je Quelle und je Weg (live und danach getrennt), alle Modi zusammen
  (`FlowIQCloud/Usage.swift`). Das ist eine Schätzung, keine Abrechnung des Dienstes.
- Statusmenü und Einstellungen zeigen „Cloud diesen Monat: X h von Y h“ (`StatusMenuModel.usageLine`,
  `RecordingSettings`); ab 80 % der Grenze steht eine Hinweiszeile („Fast erreicht“).
- Ist die Grenze erreicht: live schreibt Apple weiter, Fassungen danach werden `angehalten`. Im neuen Monat laufen
  sie **nicht** von selbst los; sie warten auf einen Klick (siehe oben).
- Das Menü sagt dann „Monatsgrenze … erreicht“ (seit v1.3, vorher fälschlich „Schlüssel fehlt oder abgelehnt“).

## Übersicht „Aufnahmen“ (v1.3.1)

- Jede Zeile nennt ihren Cloud-Zustand in Worten: `nur Mac`, `markiert, wartet (Platz n)`, `läuft`, `fertig` oder
  `angehalten: <Grund>` (`RecordingsPane`, `RecordingRow.cloudWord`).
- Über der Liste steht eine Zeile mit Zahlen: wie viele Aufnahmen warten und ihre Stunden Ton
  (`RecordingsModel.summary`). Nur Zahlen und Zustände, nie Transkript-Text.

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
