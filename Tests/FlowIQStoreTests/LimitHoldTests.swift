// What the month's limit does to work that came in while it was reached (question of 28.11.): nothing is lost.
// A dictation's after-run is queued, held without being sent, and runs once the limit no longer holds (a new
// month or a raised limit both show as `limitReached == false`). Recordings: AftercareReviewTests and the
// acceptance test theAfterRunWaitsAtTheLimitIsVisibleAndRunsInTheNextMonth. Invented text only.
import FlowIQCore
import Foundation
import Testing
@testable import FlowIQStore

struct LimitHoldTests {
    @Test func aDictationAtTheLimitIsHeldNotLostAndRunsWhenTheLimitClears() async throws {
        let rig = try AftercareReviewTests.Rig([nil])
        defer { rig.remove() }
        let aftercare = Aftercare(store: rig.store, queue: rig.queue, processor: rig.post,
                                  postEnabled: [.dictation: true], usage: rig.usage, confirmedTerms: { [] },
                                  now: { rig.clock.withLock() })
        await rig.usage.fill(true)
        let job = DictationJob(id: "d1", audio: rig.root.appending(path: "d1.aac"), language: "de",
                               insertedText: "", seconds: 4)
        await aftercare.dictationInserted(job)
        await aftercare.settle()
        #expect(await rig.post.calls == 0, "nothing is sent at the limit")
        #expect(await rig.queue.count == 1, "the job waits in the queue file")
        #expect(await rig.usage.seconds == 0)
        for trigger in [AftercareTrigger.timer, .appStart, .networkBack] {  // the limit still holds: it stays held
            await aftercare.trigger(trigger)
            await aftercare.settle()
        }
        #expect(await rig.post.calls == 0)
        #expect(await rig.queue.count == 1)
        await rig.usage.fill(false)
        await aftercare.trigger(.timer)
        await aftercare.settle()
        #expect(await rig.post.calls == 1)
        #expect(await rig.queue.count == 0)
        #expect(await aftercare.dictationResult(id: "d1") == "fertig")
        #expect(await rig.usage.seconds == 4, "counted once, when it ran")
    }
}
