import Foundation
import Testing
@testable import FlowIQCore

/// v1.3.1 (01.12.): three after-run levels per mode instead of a switch; a file of before is turned over once:
/// dictation never, call, room and devices marked only. Invented values only.
struct PostLevelTests {
    @Test func theDefaultsSendNoDictationAndOnlyMarkedRecordings() {
        let s = Settings.defaults(for: .production)
        #expect(s[.dictation].level == .never)
        for m in [RecordingMode.call, .room, .device] { #expect(s[m].level == .marked) }
        #expect(Settings.defaults(for: .development).modes.values.allSatisfy { $0.level == .never })
        #expect(ModeConfig(live: .appleLocal, post: .elevenLabs, language: .de).level == .always)
    }

    @Test func aSettingsFileOfBeforeIsTurnedOverToTheNewLevels() throws {
        let old = Data(#"""
            {"version": 1, "launchAtLogin": true, "modes": {
              "dictation": {"live": "appleLocal", "post": "elevenLabs", "language": "de-DE"},
              "call": {"live": "elevenLabsRealtime", "post": "elevenLabs", "language": "en-US"},
              "room": {"live": "appleLocal", "post": "off", "language": "de-DE"},
              "device": {"live": "appleLocal", "post": "elevenLabs", "language": "de-DE"}}}
            """#.utf8)
        let s = try Settings.decode(old, over: .defaults(for: .production))
        #expect(s.version == 2)
        #expect(s[.dictation].level == .never)
        #expect(s[.call].level == .marked && s[.device].level == .marked)
        #expect(s[.room].level == .never, "a mode that sent nothing still sends nothing")
        #expect(s[.call].live == .elevenLabsRealtime && s[.call].language == .en, "the rest stays as it was")
        let again = try Settings.decode(JSONEncoder().encode(s), over: .defaults(for: .production))
        #expect(again == s, "a file of this version is read as it is")
        var always = s
        always[.call].marked = false
        #expect(try Settings.decode(JSONEncoder().encode(always), over: .defaults(for: .production))[.call].level
                == .always, "a level chosen after the turnover stays")
    }
}
