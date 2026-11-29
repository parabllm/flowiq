import FlowIQCore
import Foundation
import Synchronization
import Testing
@testable import FlowIQStore

/// v1.3: speakers on the Mac for the call's other side and device files, written into the local version only.
struct SpeakerLabelsTests {
    static func turn(_ s: Int, _ a: Double, _ e: Double) -> SpeakerTurn { SpeakerTurn(speaker: s, start: a, end: e) }

    @Test func eachLineGetsTheSpeakerWithTheMostTimeNumberedByFirstAppearance() {
        let turns = [Self.turn(7, 0, 9), Self.turn(2, 10, 19), Self.turn(7, 20, 29)]
        #expect(SpeakerLabels.assign(starts: [0, 10, 20], mine: [true, true, true], turns: turns) == [1, 2, 1])
    }

    @Test func theOtherTracksLinesStayAndAShortSpeakerNeverWins() {
        let turns = [Self.turn(0, 0, 9), Self.turn(1, 10, 11), Self.turn(0, 11, 12), Self.turn(2, 20, 29)]
        #expect(SpeakerLabels.assign(starts: [0, 5, 10, 20], mine: [true, false, true, true], turns: turns)
            == [1, nil, 1, 2], "speaker 1 has 1 s in all and is folded; the 5 s line is the microphone's")
    }

    @Test func aLineWithoutAnySpeakerKeepsTheOneBefore() {
        let turns = [Self.turn(0, 0, 4), Self.turn(1, 40, 50)]
        #expect(SpeakerLabels.assign(starts: [0, 10, 40], mine: [true, true, true], turns: turns) == [1, 1, 2])
    }

    @Test func aShortLineOfTheOtherTrackDoesNotCutTheWindow() {
        let turns = [Self.turn(0, 0, 4), Self.turn(1, 4, 10), Self.turn(0, 10, 20)]
        #expect(SpeakerLabels.assign(starts: [0, 2, 10], mine: [true, false, true], turns: turns) == [1, nil, 2],
                "the microphone's line at 2 s used to end the window, speaker 0 won with 2 s against 6 s")
    }

    @Test func onlyTheSpeakerPartCountsNeverTheSameWordsInTheText() async throws {
        let rig = try AftercareReviewTests.Rig()
        defer { rig.remove() }
        let url = try await rig.room()
        try await rig.store.edit(url) { doc in
            doc.body = doc.title + ["**[00:00] Raum:** eins", "**[00:10] Anna:** sagt ] Raum:** im Text",
                                    "**[00:20] Raum:** drei"].joined(separator: "\n") + "\n"
        }
        let turns = [Self.turn(0, 0, 9), Self.turn(1, 10, 19), Self.turn(1, 20, 29)]
        #expect(try await rig.store.relabel(url, name: "Raum", turns: turns, others: 0) { "S\($0)" } == 2)
        #expect(VaultDoc(try Data(contentsOf: url)).lines == ["**[00:00] S1:** eins",
            "**[00:10] Anna:** sagt ] Raum:** im Text", "**[00:20] S2:** drei"])
    }

    @Test func theAfterRunDropsTheMarkOfTheLocalSpeakers() async throws {
        let rig = try AftercareReviewTests.Rig(post: false)
        defer { rig.remove() }
        let url = try await rig.room()
        try await rig.store.edit(url) { $0.fields["sprecher_lokal"] = "pyannote-community-1" }
        let t = PostTranscript(segments: [PostSegment(start: 0, speaker: "A", text: "neu")], speakersDetected: 1)
        try await rig.store.upgrade(url, with: t, mode: .room, terms: 0, source: "test", postSeconds: 1, stage: nil)
        #expect(try rig.field(url, "sprecher_lokal") == nil)
    }

    final class Seen: Sendable {
        let audio = Mutex<[String]>([])
    }

    @Test func aCallsOtherSideGetsNumberedSpeakersTheMicrophoneKeepsItsName() async throws {
        let rig = try AftercareReviewTests.Rig(), seen = Seen()
        defer { rig.remove() }
        let aftercare = Aftercare(store: rig.store, queue: rig.queue, processor: rig.post, postEnabled: [:],
                                  confirmedTerms: { [] }, speakers: { url in
            seen.audio.withLock { $0.append(url.lastPathComponent) }
            return [Self.turn(0, 0, 9), Self.turn(1, 10, 19), Self.turn(0, 20, 29)]
        })
        let live = try await rig.store.beginLive(kind: .call, startedAt: Date(), language: "de")
        for (s, who) in [(0, "Gegenseite"), (5, "Anna"), (10, "Gegenseite"), (20, "Gegenseite")] {
            await live.append(seconds: s, speaker: who, text: "Satz \(s)")
        }
        let raw = rig.locations.raw.appending(path: "call-1")
        try FileManager.default.createDirectory(at: raw, withIntermediateDirectories: true)
        for name in ["desktop.m4a", "mikrofon.m4a"] {
            try Data(repeating: 1, count: 64).write(to: raw.appending(path: name))
        }
        try await aftercare.finish(live, durationSeconds: 30, rawAudio: raw)
        await aftercare.settle()
        let doc = VaultDoc(try Data(contentsOf: live.url))
        #expect(seen.audio.withLock { $0 } == ["desktop.m4a"])
        #expect(doc.lines == ["**[00:00] Gegenseite (Sprecher 1):** Satz 0", "**[00:05] Anna:** Satz 5",
                              "**[00:10] Gegenseite (Sprecher 2):** Satz 10",
                              "**[00:20] Gegenseite (Sprecher 1):** Satz 20"])
        #expect(doc.fields["sprecher_erkannt"] == "3" && doc.fields["sprecher_lokal"] == "pyannote-community-1")
        #expect(doc.fields["panotti_phase"] == "final-lokal")
    }

    @Test func anAfterRunVersionAndASingleSpeakerStayUntouched() async throws {
        let rig = try AftercareReviewTests.Rig()
        defer { rig.remove() }
        let url = try await rig.room()
        let one = [Self.turn(0, 0, 30)], two = [Self.turn(0, 0, 1.5), Self.turn(1, 1.5, 30)]
        let before = try Data(contentsOf: url)
        #expect(try await rig.store.relabel(url, name: "Anna", turns: one, others: 0) { "S\($0)" } == 1)
        #expect(try Data(contentsOf: url) == before, "one speaker: nothing written")
        try await rig.store.edit(url) { $0.fields["panotti_phase"] = "final-elevenlabs" }
        let cloud = try Data(contentsOf: url)
        #expect(try await rig.store.relabel(url, name: "Anna", turns: two, others: 0) { "S\($0)" } == 0)
        #expect(try Data(contentsOf: url) == cloud)
    }

    @Test func withoutSeparationADeviceFileIsWrittenAsBefore() async throws {
        let rig = try AftercareReviewTests.Rig()
        defer { rig.remove() }
        let url = try await rig.aftercare.fileDevice(
            device: "dvt1600", label: "dvt1600-probe", originalName: "P.WAV", sha256: "aa", deviceSHA256: "aa",
            recordedAt: Date(timeIntervalSince1970: 1_800_000_000), seconds: 5,
            audio: rig.root.appending(path: "x.wav"),
            segments: DeviceTranscriptsTests.segments, language: .de, post: false)
        await rig.aftercare.settle()
        #expect(VaultDoc(try Data(contentsOf: url)).lines == ["**[00:01] Raum:** Probe eins"])
    }
}
