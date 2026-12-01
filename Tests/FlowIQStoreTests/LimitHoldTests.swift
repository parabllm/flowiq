// What the month's limit does to work that came in while it was reached: nothing is lost. v1.3.1 (01.12.): a job
// held at the limit does NOT start by itself in the new month; it waits for a click ("Jetzt versuchen" or "Alle
// angehaltenen starten"). Recordings: HeldNoCatchUpTests and the acceptance test
// theAfterRunWaitsAtTheLimitIsVisibleAndRunsInTheNextMonth. Invented text only.
import FlowIQCore
import Foundation
import Testing
@testable import FlowIQStore

struct LimitHoldTests {
    @Test func aDictationAtTheLimitIsHeldNotLostAndWaitsForAClick() async throws {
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
        await rig.usage.fill(false)  // the limit no longer holds (a new month looks the same)
        for trigger in [AftercareTrigger.timer, .appStart, .networkBack] {  // v1.3.1: no trigger starts it by itself
            await aftercare.trigger(trigger)
            await aftercare.settle()
        }
        #expect(await rig.post.calls == 0, "a held job waits for a click, it never catches up by itself")
        #expect(await rig.queue.count == 1)
        await aftercare.trigger(.click)  // "Jetzt versuchen" or one row's button is not "Alle angehaltenen starten"
        await aftercare.settle()
        #expect(await rig.post.calls == 0, "a plain click must not start what the month's limit held")
        await aftercare.trigger(.startHeld)
        await aftercare.settle()
        #expect(await rig.post.calls == 1)
        #expect(await rig.queue.count == 0)
        #expect(await aftercare.dictationResult(id: "d1") == "fertig")
        #expect(await rig.usage.seconds == 4, "counted once, when it ran")
    }

    @Test func aRecordingAndAClickedJobGoBeforeOldDictations() {
        func job(_ id: String, _ mode: RecordingMode, choice: PostService? = nil) -> QueuedJob {
            QueuedJob(id: id, file: nil, audio: [], mode: mode, language: "de", seconds: 1, due: .distantPast,
                      choice: choice)
        }
        var jobs = [job("d1", .dictation), job("d2", .dictation), job("c1", .call), job("r1", .room)]
        #expect(Aftercare.first(jobs) { _ in true }?.id == "c1", "the call came in after the dictations")
        #expect(Aftercare.first(jobs) { $0.mode == .dictation }?.id == "d1")
        jobs.append(job("d3", .dictation, choice: .elevenLabs))
        #expect(Aftercare.first(jobs) { _ in true }?.id == "d3", "a click with its own service first")
        #expect(Aftercare.first([]) { _ in true } == nil)
    }

    @Test func theClickOnAllHeldMarksOldRecordingsSoTheyRunAtTheMarkedLevel() async throws {
        let rig = try AftercareReviewTests.Rig([nil])
        defer { rig.remove() }
        var held = QueuedJob(id: "r1", file: "/x/raum.md", audio: [], mode: .room, language: "de", seconds: 1,
                             due: .distantPast)
        held.held = true
        var dictation = QueuedJob(id: "d1", file: nil, audio: [], mode: .dictation, language: "de", seconds: 1,
                                  due: .distantPast)
        dictation.held = true
        await rig.queue.put(held)
        await rig.queue.put(dictation)
        await rig.queue.release(paused: true, held: true, at: Date())
        let jobs = await rig.queue.jobs
        #expect(jobs.allSatisfy { !$0.held })
        #expect(jobs.first { $0.id == "r1" }?.marked == true, "a held recording from before v1.3.1 was never marked")
        #expect(jobs.first { $0.id == "d1" }?.marked == nil, "a dictation is never marked, its level decides")
    }

    /// Review 01.12.: "Genauere Fassung starten" at one recording released every held job of the month's limit.
    @Test func oneRecordingsClickStartsOnlyItsOwnJob() async throws {
        let rig = try AftercareReviewTests.Rig([nil])
        defer { rig.remove() }
        for id in ["a", "b"] {
            var job = QueuedJob(id: id, file: "/x/\(id).md", audio: [], mode: .call, language: "de", seconds: 1,
                                due: .distantFuture)
            job.held = true
            await rig.queue.put(job)
        }
        #expect(await rig.queue.release(file: "/x/a.md", at: .distantPast))
        #expect(await rig.queue.release(file: "/x/c.md", at: .distantPast) == false, "no job, nothing happens")
        let jobs = await rig.queue.jobs
        let a = jobs.first { $0.id == "a" }, b = jobs.first { $0.id == "b" }
        #expect(a?.held == false && a?.marked == true && a?.due == .distantPast)
        #expect(b?.held == true && b?.marked == nil && b?.due == .distantFuture, "the other job stays held")
    }
}
