// An after-run held at the month's limit said "ElevenLabs-Schlüssel fehlt oder abgelehnt" (analysis 29.11.):
// the held job counts as paused, and the menu read every pause as a key problem. At the limit it names the limit.
import FlowIQStore
import Testing
@testable import FlowIQ

@Suite struct LimitHintTests {
    @Test func heldAtTheLimitSaysLimit() {
        var ui = AppModel.Shown()
        (ui.post, ui.cloudSeconds, ui.tapRunning) = (.paused(count: 3), 600 * 60, true)
        let list = AppModel.alerts(ui, silent: false, limit: 600)
        #expect(list.contains(.limitReached(600)))
        #expect(!list.contains(.keyRejected))
    }
    @Test func pausedBelowTheLimitStillSaysKey() {
        var ui = AppModel.Shown()
        (ui.post, ui.cloudSeconds, ui.tapRunning) = (.paused(count: 1), 60, true)
        #expect(AppModel.alerts(ui, silent: false, limit: 600).contains(.keyRejected))
    }
}
