import FlowIQCore
import Testing
@testable import FlowIQCloud

/// v1.3.1: which levels a mode takes and what the policy lets through. Invented values only.
struct PostLevelChoiceTests {
    @Test func aDictationTakesNeverAndAlwaysTheRecordingsAllThreeLevels() throws {
        var s = Settings.defaults(for: .production)
        #expect(throws: ModeChoiceError.notOffered) { try s.set(.dictation, level: .marked, hasKey: true) }
        #expect(throws: ModeChoiceError.keyMissing) { try s.set(.room, level: .always, hasKey: false) }
        try s.set(.dictation, level: .always, hasKey: true)
        try s.set(.room, level: .always, hasKey: false, openRouterKey: true)
        #expect(s.effective(.dictation, hasKey: true).level == .always)
        #expect(s.effective(.room, hasKey: true).level == .always)
        #expect(s.effective(.call, hasKey: true).level == .marked)
        #expect(s.effective(.call, hasKey: false).level == .never, "no key: nothing goes, whatever the level")
        try s.set(.call, level: .never, hasKey: true)
        try s.set(.device, level: .marked, hasKey: true)
        #expect(s[.call].level == .never && s[.device].level == .marked)
        #expect(CloudPolicy(settings: s, hasKey: true).allows(.post, for: .device), "a marked recording may go")
        #expect(!CloudPolicy(settings: s, hasKey: true).allows(.post, for: .call))
    }
}
