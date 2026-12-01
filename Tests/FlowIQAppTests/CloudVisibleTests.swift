import FlowIQCloud
import FlowIQCore
import Foundation
import Testing
@testable import FlowIQ

/// v1.3.1 (01.12.): the menu and the "Aufnahmen" list make the cloud use visible, in words and numbers only.
/// Invented values only.
@Suite struct CloudVisibleTests {
    // MARK: 2, the mark in the running menu

    static func running(_ level: PostLevel, marked: Bool = false) -> [MenuEntry] {
        var s = MenuState(profile: .production, settings: .defaults(for: .production), hasKey: true)
        s.settings[.call].marked = level == .marked
        s.settings[.call].post = level == .never ? .off : .elevenLabs
        var r = Running(kind: .call, language: .de, started: .now)
        r.marked = marked
        s.running = [r]
        return StatusMenuModel.entries(s)
    }

    @Test func aRunningRecordingCanBeMarkedOnlyAtTheLevelMarked() {
        let mark = Self.running(.marked).first { $0.id == "callMark" }
        #expect(mark?.title == "Diese Aufnahme genau (Cloud)" && mark?.action == .markCloud(.call))
        #expect(mark?.checked == false)
        #expect(Self.running(.marked, marked: true).first { $0.id == "callMark" }?.checked == true)
        #expect(!Self.running(.always).contains { $0.id == "callMark" }, "at `immer` it goes anyway")
        #expect(!Self.running(.never).contains { $0.id == "callMark" })
    }

    // MARK: 3, "Alle angehaltenen starten"

    @Test func heldJobsOfferOneMenuClickToStartThem() {
        var s = MenuState(profile: .production, settings: .defaults(for: .production))
        #expect(!StatusMenuModel.entries(s).contains { $0.id == "startHeld" })
        s.heldCount = 3
        let row = StatusMenuModel.entries(s).first { $0.id == "startHeld" }
        #expect(row?.title == "Alle angehaltenen starten" && row?.action == .startHeld && row?.badge == 3)
    }

    // MARK: 6, "Cloud diesen Monat: X h von Y h"

    @Test func theMenuAndTheSettingsNameTheMonthUseWithTheLimit() {
        var s = MenuState(profile: .production, settings: .defaults(for: .production))
        s.cloudSeconds = 2.5 * 3600
        s.limitMinutes = 300
        let line = StatusMenuModel.usageLine(s)
        #expect(line.title == "Cloud diesen Monat: 2 h 30 min von 5 h")
        s.limitMinutes = nil
        #expect(StatusMenuModel.usageLine(s).title == "Cloud diesen Monat: 2 h 30 min")
    }

    @Test func fromEightyPercentTheHintLineAppears() {
        var ui = AppModel.Shown()
        ui.tapRunning = true
        (ui.cloudSeconds, ui.post) = (300 * 60 * 0.79, .idle)
        func isNear(_ a: AppAlert) -> Bool { if case .cloudNearLimit = a { true } else { false } }
        #expect(!AppModel.alerts(ui, silent: false, limit: 300).contains(where: isNear))
        ui.cloudSeconds = 300 * 60 * 0.85
        let near = AppModel.alerts(ui, silent: false, limit: 300).first(where: isNear)
        #expect(near == .cloudNearLimit(255, 300))
        #expect(near?.text == "Cloud diesen Monat: 4 h 15 min von 5 h verbraucht")
        #expect(near?.step.title == "" && near?.step.action == nil, "a hint line, no step")
    }

    // MARK: 7, the "Aufnahmen" list

    @Test func eachRowShowsItsCloudStateInWords() {
        #expect(RecordingRow.cloudWord(.local, place: nil, hold: nil) == "nur Mac")
        #expect(RecordingRow.cloudWord(.marked, place: 2, hold: nil) == "markiert, wartet (Platz 2)")
        #expect(RecordingRow.cloudWord(.waiting, place: 4, hold: nil) == "wartet (Platz 4)")
        #expect(RecordingRow.cloudWord(.running, place: nil, hold: nil) == "läuft")
        #expect(RecordingRow.cloudWord(.done, place: nil, hold: nil) == "fertig")
        #expect(RecordingRow.cloudWord(.paused, place: nil, hold: "Monatsgrenze erreicht")
            == "angehalten: Monatsgrenze erreicht")
    }

    @Test func theSummaryLineNamesWaitingRecordingsAndHours() {
        func row(_ duration: String, _ name: String) -> RecordingRow {
            RecordingRow(url: URL(filePath: "/x/\(name).md"), date: .now, kind: "Raum", duration: duration,
                         language: "Deutsch", live: "Mitschrift auf dem Mac", post: .waiting, audio: nil)
        }
        let rows = [row("30:00", "a"), row("01:30:00", "b"), row("15:00", "c")]  // 30 min + 90 min waiting = 2 h
        let places = ["/x/a.md": CloudPlace(place: 1, marked: false), "/x/b.md": CloudPlace(place: 2, marked: true)]
        let line = RecordingsModel.summary(rows: rows, places: places)
        #expect(line == "2 Aufnahmen warten · 2,0 h Ton")
    }
}
