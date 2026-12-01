import FlowIQCore
import FlowIQLog
import Foundation
import Testing
@testable import FlowIQStore

/// v1.3.1 (01.12.): at the level `nur markierte` a recording goes to the cloud only when it was marked, during the
/// recording (menu) or afterwards (button in "Aufnahmen"); the header says `cloud: markiert|aus`. Invented text only.
struct MarkTests {
    typealias Rig = AftercareReviewTests.Rig

    static func marked(_ rig: Rig) -> Aftercare {
        Aftercare(store: rig.store, queue: rig.queue, processor: rig.post, postEnabled: [:], onlyMarked: [.room],
                  usage: rig.usage, confirmedTerms: { [] }, now: { rig.clock.withLock() })
    }
    static func room(_ rig: Rig, _ aftercare: Aftercare, mark: Bool) async throws -> URL {
        let live = try await rig.store.beginLive(kind: .room, startedAt: rig.clock.withLock(), language: "de")
        await live.append(seconds: 2, speaker: "Anna", text: "ein Satz")
        if mark { await aftercare.mark(live.url) }
        let raw = rig.locations.raw.appending(path: "raum-\(UUID().uuidString.prefix(4)).m4a")
        try Data(repeating: 1, count: 64).write(to: raw)
        try await aftercare.finish(live, durationSeconds: 30, rawAudio: raw)
        await aftercare.settle()
        return live.url
    }

    @Test func anUnmarkedRecordingStaysOnTheMac() async throws {
        let rig = try Rig([nil])
        defer { rig.remove() }
        let aftercare = Self.marked(rig)
        let file = try await Self.room(rig, aftercare, mark: false)
        #expect(await rig.post.calls == 0)
        #expect(await rig.queue.count == 0, "without a mark it never enters the queue")
        #expect(try rig.field(file, "cloud") == "aus")
        #expect(try rig.field(file, "panotti_phase") == "final-lokal")
    }

    @Test func aRecordingMarkedWhileItRunsGoesAtItsStop() async throws {
        let rig = try Rig([nil])
        defer { rig.remove() }
        let aftercare = Self.marked(rig)
        let file = try await Self.room(rig, aftercare, mark: true)
        #expect(await rig.post.calls == 1)
        #expect(try rig.field(file, "cloud") == "markiert")
        #expect(try rig.field(file, "panotti_phase") == "final-elevenlabs")
        #expect(await !aftercare.isMarked(file), "the mark is used up with the stop")
    }

    @Test func theButtonAfterwardsMarksAndStartsIt() async throws {
        let rig = try Rig([nil])
        defer { rig.remove() }
        let aftercare = Self.marked(rig)
        let file = try await Self.room(rig, aftercare, mark: false)
        try await aftercare.postNow(file, mode: .room, choice: nil, model: nil)
        await aftercare.settle()
        #expect(await rig.post.calls == 1)
        #expect(try rig.field(file, "cloud") == "markiert")
    }

    @Test func aMarkTakenBackKeepsItOnTheMacAndAWaitingUnmarkedJobWaits() async throws {
        let rig = try Rig([nil])
        defer { rig.remove() }
        let aftercare = Self.marked(rig)
        let live = try await rig.store.beginLive(kind: .room, startedAt: rig.clock.withLock(), language: "de")
        await aftercare.mark(live.url)
        await aftercare.mark(live.url, false)
        #expect(await !aftercare.isMarked(live.url))
        await rig.aftercare.setPostEnabled(false, marked: true, for: .room)  // the old switch on, then `marked`
        _ = try await rig.room()
        #expect(await rig.post.calls == 0, "a job without a mark does not run at the level `marked`")
        #expect(await rig.aftercare.visibleState == .idle)
    }
}
