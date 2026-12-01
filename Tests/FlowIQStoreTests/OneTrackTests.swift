import FlowIQCore
import FlowIQLog
import Foundation
import Synchronization
import Testing
@testable import FlowIQStore

/// v1.3.1 (01.12.): a call's after-run sends one mixed mono track instead of two, and counts it once; own lines
/// stay the owner's by their time against the microphone track's lines. Invented text only.
struct OneTrackTests {
    typealias Rig = AftercareReviewTests.Rig

    /// A service that remembers the audio of every job it was asked for.
    actor Scribe: PostProcessor {
        nonisolated let name = "test"
        var seen: [PostJob] = []
        func process(_ job: PostJob) async throws -> PostTranscript {
            seen.append(job)
            return PostTranscript(segments: [PostSegment(start: 0, speaker: "A", text: "fertig")], speakersDetected: 1)
        }
        func sentAudio() -> [URL] { seen.flatMap(\.audio) }
    }

    /// What the mixer was asked for, one list of file names per call.
    final class Asked: Sendable {
        private let items = Mutex<[[String]]>([])
        func note(_ names: [String]) { items.withLock { $0.append(names) } }
        var all: [[String]] { items.withLock { $0 } }
    }

    /// A mixer that writes one dummy file into the archive and remembers what it was asked.
    final class Mixer: Sendable {
        let asked = Asked(), folder: URL
        init(folder: URL) { self.folder = folder }
        var closure: Aftercare.Mixer {
            let asked = self.asked, folder = self.folder
            return { files in
                asked.note(files.map(\.lastPathComponent))
                let out = folder.appending(path: "gemischt.m4a")
                do { try Data(repeating: 2, count: 64).write(to: out) } catch { return nil }
                return out
            }
        }
    }

    static func rig(_ rig: Rig, scribe: Scribe, mixer: Mixer?) -> Aftercare {
        Aftercare(store: rig.store, queue: rig.queue, processor: scribe, postEnabled: [.call: true],
                  usage: rig.usage, confirmedTerms: { [] }, mixTracks: mixer?.closure, now: { rig.clock.withLock() })
    }

    static func call(_ rig: Rig, _ aftercare: Aftercare, owner: String = "Anna") async throws -> URL {
        let live = try await rig.store.beginLive(kind: .call, startedAt: rig.clock.withLock(), language: "de")
        await live.append(seconds: 2, speaker: owner, text: "mein Satz")
        await live.append(seconds: 6, speaker: "Gegenseite", text: "ihr Satz")
        let raw = rig.locations.raw.appending(path: "call-\(UUID().uuidString.prefix(4))")
        try FileManager.default.createDirectory(at: raw, withIntermediateDirectories: true)
        for name in ["mikrofon.m4a", "desktop.m4a"] {
            try Data(repeating: 1, count: 64).write(to: raw.appending(path: name))
        }
        try await aftercare.finish(live, durationSeconds: 30, rawAudio: raw)
        await aftercare.settle()
        return live.url
    }

    @Test func aCallGoesOutAsOneMixedTrackAndCountsOnce() async throws {
        let rig = try Rig()
        defer { rig.remove() }
        let scribe = Scribe(), mixer = Mixer(folder: rig.locations.archiveAudio)
        let aftercare = Self.rig(rig, scribe: scribe, mixer: mixer)
        _ = try await Self.call(rig, aftercare)
        let sent = await scribe.sentAudio()
        #expect(sent.count == 1, "the after-run sent \(sent.count) tracks, not one mixed file")
        #expect(sent.first?.lastPathComponent == "gemischt.m4a")
        #expect(mixer.asked.all == [["desktop.m4a", "mikrofon.m4a"]], "both tracks went into the mix")
        #expect(await rig.usage.seconds == 30, "one mixed track counts once, not twice")
        let mix = rig.locations.archiveAudio.appending(path: "gemischt.m4a")
        let left = FileManager.default.fileExists(atPath: mix.path)
        #expect(!left, "the mix is only the upload: it must not stay in the archive")
    }

    @Test func withoutAMixerACallKeepsItsTwoTracks() async throws {
        let rig = try Rig()
        defer { rig.remove() }
        let scribe = Scribe()
        let aftercare = Self.rig(rig, scribe: scribe, mixer: nil)
        _ = try await Self.call(rig, aftercare)
        #expect(await scribe.sentAudio().count == 2, "without a mixer the two tracks stay")
        #expect(await rig.usage.seconds == 60, "two tracks count twice")
    }

    /// Own lines of the mixed call keep the owner's name; the other side's line between two own lines stays theirs.
    @Test func ownLinesKeepTheOwnersNameByTheirTime() {
        let segments = [PostSegment(start: 1, speaker: "speaker_0", text: "mein Satz"),
                        PostSegment(start: 12, speaker: "speaker_1", text: "ihre Antwort"),
                        PostSegment(start: 25, speaker: "speaker_0", text: "wieder meins"),
                        PostSegment(start: 60, speaker: "speaker_1", text: "ihr Satz")]
        let own = SpeakerLabels.ownSegments(segments, starts: [1, 10, 25, 58], mine: [true, false, true, false],
                                            owner: "Anna")
        #expect(own.map(\.speaker) == ["Anna", "speaker_1", "Anna", "speaker_1"],
                "the line at 12 s lies in the other side's stretch from 10 s, not in the owner's from 1 s")
    }
}
