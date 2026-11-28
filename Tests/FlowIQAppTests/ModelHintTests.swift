// The speech model in menu and Einrichten (28.11.): a missing model is said with its one step while nothing
// records, a failed dictation names it, the download shows its share. Pure model tests, no window, no Apple model.
import FlowIQCore
import FlowIQSpeech
import Testing
@testable import FlowIQ

@MainActor @Suite struct ModelHintTests {
    private func alerts(_ edit: (inout AppModel.Shown) -> Void) -> [AppAlert] {
        var ui = AppModel.Shown()
        ui.tapRunning = true
        edit(&ui)
        return AppModel.alerts(ui, silent: false, limit: 0)
    }
    private func entry(_ alert: AppAlert) -> MenuEntry {
        var s = MenuState(profile: .production, settings: .defaults(for: .production))
        s.alerts = [alert]
        return StatusMenuModel.entries(s)[0]
    }

    /// The old code offered "Sprachmodell laden" only while a recording ran without the model.
    @Test func aMissingModelIsSaidWithItsStepWhileNothingRecords() {
        let list = alerts { $0.models = [.de: .downloadable] }
        #expect(list == [.modelMissing(.de, .downloadable, dictation: false)])
        let row = entry(list[0])
        #expect(row.title == "Sprachmodell Deutsch fehlt" && row.detail == "Sprachmodell laden")
        #expect(row.action == .installModel(.de) && row.kind == .alert)
        #expect(alerts { $0.models = [.de: .installed] }.isEmpty)
        #expect(alerts { _ in }.isEmpty)  // not read yet: nothing is claimed
    }

    @Test func anUnsupportedLanguageHasNoDownloadStep() {
        let row = entry(.modelMissing(.de, .unsupported, dictation: false))
        #expect(row.title == "Sprachmodell Deutsch fehlt: Sprache auf diesem Mac nicht verfügbar")
        #expect(row.action == nil && row.detail == "")
        #expect(ModelRow.purpose(.unsupported) == "Sprache auf diesem Mac nicht verfügbar")
    }

    @Test func aFailedDownloadOffersTheStepAgain() {
        let row = entry(alerts { $0.models = [.de: .failed("Netz weg")] }[0])
        #expect(row.title == "Sprachmodell Deutsch nicht geladen" && row.action == .installModel(.de))
        #expect(ModelRow.purpose(.failed("Netz weg")) == "Laden gescheitert: Netz weg")
    }

    /// Before: "Diktat nicht erkannt, der Ton ist gesichert" with "Erneut erkennen", which failed again.
    @Test func aDictationThatFailedForTheModelNamesItAndOffersTheDownload() {
        let list = alerts { ($0.models, $0.dictationFailed) = ([.de: .downloadable], true) }
        #expect(list == [.modelMissing(.de, .downloadable, dictation: true)])
        let row = entry(list[0])
        #expect(row.title == "Diktat nicht erkannt: Sprachmodell Deutsch fehlt")
        #expect(row.detail == "Sprachmodell laden" && row.action == .installModel(.de))
        // once the model is there, the kept audio is offered again
        let after = alerts { ($0.models, $0.dictationFailed) = ([.de: .installed], true) }
        #expect(after == [.dictationFailed(audio: true)] && entry(after[0]).action == .recognizeAgain)
        // a refused microphone is no model matter: both lines
        let mic = alerts { ($0.models, $0.dictationFailed) = ([.de: .downloadable], false) }
        #expect(mic == [.modelMissing(.de, .downloadable, dictation: false), .dictationFailed(audio: false)])
    }

    @Test func theDownloadIsAnActivityLineWithItsShareNotAWarning() {
        #expect(alerts { $0.models = [.de: .downloading(0.42)] }.isEmpty)
        let line = { (s: ModelState) in
            AppModel.activity(locked: false, starting: [], stopping: [], afterRun: [], importing: .hidden,
                              models: [.de: s, .en: .installed])
        }
        #expect(line(.downloading(0.42)) == ["Sprachmodell Deutsch wird geladen · 42 %"])
        #expect(line(.downloading(nil)) == ["Sprachmodell Deutsch wird geladen · wartet auf Netz"])
        #expect(line(.installed).isEmpty && line(.downloadable).isEmpty)
        #expect(ModelRow.purpose(.downloading(0.07)) == "wird geladen · 7 %")
        #expect(ModelRow.purpose(.downloadable) == "Erkennung auf dem Mac, einmalig laden")
    }

    @Test func theLiveLineOfARecordingIsNotSaidTwice() {
        let list = alerts {
            ($0.models, $0.troubles) = ([.de: .installed, .en: .downloadable], [.call: .modelMissing(.en)])
        }
        #expect(list == [.trouble(.modelMissing(.en))])
    }

    @Test func theModelIsTheNextStepOnceEveryRightIsThere() {
        #expect(SetupView.nextModel([.de: .downloadable], open: false) == .de)
        #expect(SetupView.nextModel([.de: .downloadable], open: true) == nil)  // a right comes first
        #expect(SetupView.nextModel([.de: .installed, .en: .failed("x")], open: false) == .en)
        #expect(SetupView.nextModel([.de: .installed], open: false) == nil)
        #expect(SetupView.nextModel([.de: .downloading(0.5)], open: false) == nil)
        #expect(SetupView.nextModel([.de: .unsupported], open: false) == nil)
    }
}
