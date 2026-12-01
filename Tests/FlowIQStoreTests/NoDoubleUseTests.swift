import FlowIQCore
import Foundation
import Testing
@testable import FlowIQStore

/// v1.3.1 (01.12.): a recording that ran live via ElevenLabs is never sent again automatically after the stop, not
/// even with level `immer`; only a click (the button "Genauere Fassung starten") sends it. Invented text only.
struct NoDoubleUseTests {
    typealias Rig = AftercareReviewTests.Rig

    static func aftercare(_ rig: Rig) -> Aftercare {
        Aftercare(store: rig.store, queue: rig.queue, processor: rig.post, postEnabled: [.room: true],
                  usage: rig.usage, confirmedTerms: { [] }, now: { rig.clock.withLock() })
    }

    static func room(_ rig: Rig, _ aftercare: Aftercare, live source: LiveEngine) async throws -> URL {
        let live = try await rig.store.beginLive(kind: .room, startedAt: rig.clock.withLock(), language: "de",
                                                 liveSource: source)
        await live.append(seconds: 2, speaker: "Anna", text: "ein Satz")
        let raw = rig.locations.raw.appending(path: "raum-\(UUID().uuidString.prefix(4)).m4a")
        try Data(repeating: 1, count: 64).write(to: raw)
        try await aftercare.finish(live, durationSeconds: 30, rawAudio: raw)
        await aftercare.settle()
        return live.url
    }

    @Test func aRecordingThatRanLiveCloudIsNotSentAgainAtTheStop() async throws {
        let rig = try Rig([nil])
        defer { rig.remove() }
        let aftercare = Self.aftercare(rig)  // level `immer`: postEnabled on for the room
        let file = try await Self.room(rig, aftercare, live: .elevenLabsRealtime)
        #expect(await rig.post.calls == 0, "a recording that ran live cloud is never sent again by itself")
        #expect(await rig.queue.count == 0, "nothing is queued")
        #expect(try rig.field(file, "cloud") == "aus")
        #expect(try rig.field(file, "panotti_phase") == "final-lokal")
    }

    @Test func aClickStillSendsALiveCloudRecording() async throws {
        let rig = try Rig([nil])
        defer { rig.remove() }
        let aftercare = Self.aftercare(rig)
        let file = try await Self.room(rig, aftercare, live: .elevenLabsRealtime)
        #expect(await rig.post.calls == 0)
        try await aftercare.postNow(file, mode: .room, choice: nil, model: nil)  // the button
        await aftercare.settle()
        #expect(await rig.post.calls == 1, "a click sends it once more")
        #expect(try rig.field(file, "panotti_phase") == "final-elevenlabs")
    }

    /// Review 01.12.: "Diese Aufnahme genau (Cloud)" is a click too, so a marked live cloud recording still goes.
    @Test func aMarkDuringALiveCloudRecordingStillSendsIt() async throws {
        let rig = try Rig([nil])
        defer { rig.remove() }
        let aftercare = Aftercare(store: rig.store, queue: rig.queue, processor: rig.post, postEnabled: [.room: false],
                                  onlyMarked: [.room], usage: rig.usage, confirmedTerms: { [] },
                                  now: { rig.clock.withLock() })
        let live = try await rig.store.beginLive(kind: .room, startedAt: rig.clock.withLock(), language: "de",
                                                 liveSource: .elevenLabsRealtime)
        await live.append(seconds: 2, speaker: "Anna", text: "ein Satz")
        await aftercare.mark(live.url)
        let raw = rig.locations.raw.appending(path: "raum-mark.m4a")
        try Data(repeating: 1, count: 64).write(to: raw)
        try await aftercare.finish(live, durationSeconds: 30, rawAudio: raw)
        await aftercare.settle()
        #expect(await rig.post.calls == 1, "the mark is the owner's click: it goes once")
        #expect(try rig.field(live.url, "cloud") == "markiert")
    }

    @Test func aLocalRecordingStillGoesByItself() async throws {
        let rig = try Rig([nil])
        defer { rig.remove() }
        let aftercare = Self.aftercare(rig)
        _ = try await Self.room(rig, aftercare, live: .appleLocal)
        #expect(await rig.post.calls == 1, "a local recording goes by itself at the level `immer`")
    }
}
