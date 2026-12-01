import FlowIQCore
import Foundation
import Testing
@testable import FlowIQStore

/// v1.3.1 (01.12.): a job held at the month's limit does not start by itself in the new month; it waits for a
/// click ("Jetzt versuchen" or "Alle angehaltenen starten"). Invented text only.
struct HeldNoCatchUpTests {
    typealias Rig = AftercareReviewTests.Rig

    /// The limit is reached, a job is held; the limit clears (a new month looks the same: `limitReached == false`),
    /// but no timer, start or network brings the held job back; only a click runs it.
    @Test func aJobHeldAtTheLimitNeverStartsByItselfInTheNewMonth() async throws {
        let rig = try Rig([nil])
        defer { rig.remove() }
        await rig.usage.fill(true)
        let file = try await rig.room()
        await rig.later(60)
        #expect(await rig.post.calls == 0, "nothing is sent at the limit")
        #expect(try rig.field(file, "nachlauf") == "angehalten")
        await rig.usage.fill(false)  // the new month: the limit no longer holds
        for trigger in [AftercareTrigger.timer, .timer, .appStart, .networkBack] { await rig.later(60, trigger) }
        #expect(await rig.post.calls == 0, "no trigger starts a held job by itself (v1.3.1)")
        #expect(await rig.queue.count == 1, "it waits in the queue, visibly")
        #expect(await rig.aftercare.holds()[file.path] == "Monatsgrenze erreicht", "the reason is the limit")
        await rig.later(1, .click)  // "Jetzt versuchen" retries paused jobs, never held ones (review 01.12.)
        #expect(await rig.post.calls == 0, "a plain click does not start what the limit held")
        await rig.later(1, .startHeld)  // "Alle angehaltenen starten"
        #expect(await rig.post.calls == 1, "the click on all held runs it")
        #expect(try rig.field(file, "panotti_phase") == "final-elevenlabs")
    }

    /// A second held job also waits for the click; "Alle angehaltenen starten" runs all of them.
    @Test func oneClickStartsEveryHeldJob() async throws {
        let rig = try Rig([nil, nil])
        defer { rig.remove() }
        await rig.usage.fill(true)
        _ = try await rig.room()
        _ = try await rig.room()
        await rig.later(60)
        #expect(await rig.queue.count == 2)
        await rig.usage.fill(false)
        await rig.later(90_000, .timer)
        #expect(await rig.post.calls == 0)
        await rig.later(1, .startHeld)
        #expect(await rig.post.calls == 2)
        #expect(await rig.queue.count == 0)
    }
}
