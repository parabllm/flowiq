// The live file as the recorder's sink writes it (28.11.): sections joined into lines, a phantom "you" dropped
// in a German recording and kept in an English one. A real live transcript in a throwaway folder, invented words.
import FlowIQCore
import FlowIQLog
import FlowIQSpeech
import FlowIQStore
import Foundation
import Testing
@testable import FlowIQ

@Suite struct LiveLineSinkTests {
    private func section(_ words: String, at start: Double) -> LiveSegment {
        LiveSegment(words: words.split(separator: " ").enumerated().map { n, w in
            TimedWord(text: String(w), start: start + Double(n) * 0.2, end: start + Double(n + 1) * 0.2,
                      confidence: nil)
        }, speaker: nil)
    }
    /// A live transcript in a throwaway folder and the sinks of its tracks, sharing their open lines as in a call.
    final class Rig: Sendable {
        let root = FileManager.default.temporaryDirectory.appending(path: "flowiq-zeilen-\(UUID().uuidString)")
        let transcript: LiveTranscript, log: EventLog, shared = Joined(), german: Bool
        init(german: Bool) async throws {
            let paths = Paths(profile: .development, applicationSupport: root)
            let base = paths.support  // development writes below its data folder only
            let place = StoreLocations(transcripts: base.appending(path: "ablage"), raw: base.appending(path: "audio"),
                                       archiveAudio: base.appending(path: "audio"),
                                       liveLink: base.appending(path: "live.md"), dataFolder: base)
            let fs = SafeFS(paths: paths)
            try paths.prepare(using: fs)
            for folder in [place.transcripts, place.archiveAudio] { try fs.makeFolder(folder) }
            (log, self.german) = (EventLog(directory: paths.log, fs: fs), german)
            let store = TranscriptStore(locations: place, fs: fs, log: log, speakerName: "Anna")
            transcript = try await store.beginLive(kind: .call, startedAt: .now, language: german ? "de" : "en")
        }
        func sink(_ speaker: String = "Anna") -> TranscriptSink {
            TranscriptSink(transcript: transcript, speaker: speaker, started: .now, lost: FallbackFlag(),
                           lines: shared, german: german, log: log)
        }
        /// The file's lines that hold `mark`: "**[" for written lines, "spricht gerade" for the open one.
        func file(_ mark: String = "**[") throws -> [String] {
            try String(contentsOf: transcript.url, encoding: .utf8).split(separator: "\n").map(String.init)
                .filter { $0.contains(mark) }
        }
        func remove() { do { try FileManager.default.removeItem(at: root) } catch { Issue.record(error) } }
    }
    /// Feeds the sections of one speaker, flushes as the stop does, and returns the written lines.
    private func lines(german: Bool, _ sections: [LiveSegment], volatile: String? = nil) async throws -> [String] {
        let rig = try await Rig(german: german), sink = rig.sink()
        defer { rig.remove() }
        for s in sections { await sink.accepted(s, from: .appleLocal) }
        if let volatile {
            await sink.partial(volatile, from: .appleLocal)
            return try rig.file("spricht gerade")
        }
        await sink.flush()
        return try rig.file()
    }

    /// Review W2: in a call the other side speaks from 0 s on and its line is still open, Anna answers at 8 s and
    /// falls silent, so her line closes first. Before, the file read [00:08] Anna, then [00:00] Gegenseite.
    @Test func aCallsLinesReachTheFileInTimeOrder() async throws {
        let rig = try await Rig(german: true), anna = rig.sink(), other = rig.sink("Gegenseite")
        defer { rig.remove() }
        await other.accepted(section("ich erkläre das jetzt einmal ganz", at: 0), from: .appleLocal)
        await other.accepted(section("in Ruhe von vorn", at: 1.4), from: .appleLocal)
        await anna.accepted(section("ja genau", at: 8), from: .appleLocal)
        await anna.accepted(section("und weiter", at: 8.4 + LineJoiner.pause), from: .appleLocal)  // closes "ja genau"
        var file = try rig.file()
        #expect(file.count == 2, "\(file)")
        #expect(file.first?.contains("[00:00] Gegenseite") == true && file.last?.hasSuffix("ja genau") == true)
        await other.accepted(section("also dann", at: 12), from: .appleLocal)
        await anna.flush()  // the stop: every open line, oldest first
        file = try rig.file()
        #expect(file.map { String($0.dropFirst(3).prefix(5)) } == ["00:00", "00:08", "00:09", "00:12"], "\(file)")
        #expect(file.joined().components(separatedBy: "in Ruhe von vorn").count == 2, "no text twice")
    }

    /// A note (live recognition out) and a dictation's line stand after what was said before them.
    @Test func aNoteComesAfterTheLineThatWasOpenBeforeIt() async throws {
        let rig = try await Rig(german: true), anna = rig.sink()
        defer { rig.remove() }
        await anna.accepted(section("das war vorher", at: 3), from: .appleLocal)
        await anna.failed(at: 6, .recognizerFailed)
        let all = try String(contentsOf: rig.transcript.url, encoding: .utf8).split(separator: "\n").map(String.init)
        let said = try #require(all.firstIndex { $0.hasSuffix("das war vorher") })
        let note = try #require(all.firstIndex { $0.contains("Live-Erkennung ausgefallen") })
        #expect(said < note)
    }

    /// Before: three lines, one per section, the middle one a single word.
    @Test func sectionsOfOneThoughtAreOneLineInTheFile() async throws {
        let out = try await lines(german: true, [section("wir fangen an", at: 2), section("genau", at: 2.9),
                                                 section("mit dem ersten Punkt", at: 3.4),
                                                 section("jetzt etwas Neues", at: 9)])
        #expect(out.count == 2, "\(out)")
        #expect(out.first?.hasSuffix("wir fangen an genau mit dem ersten Punkt") == true)
        #expect(out.first?.contains("[00:02]") == true && out.last?.hasSuffix("jetzt etwas Neues") == true)
    }

    @Test func theOpenLineShowsAsSpokenNowWithThePartialText() async throws {
        let out = try await lines(german: true, [section("wir fangen an", at: 2)], volatile: "und dann")
        #expect(out.count == 1 && out[0].contains("wir fangen an und dann"), "\(out)")
    }

    /// Before: a line "you" in the German transcript for a stretch of silence.
    @Test func aPhantomYouIsNoLineInAGermanRecordingButStaysInAnEnglishOne() async throws {
        let sections = [section("erster Satz", at: 1), section("You.", at: 8), section("zweiter Satz", at: 15)]
        let german = try await lines(german: true, sections)
        #expect(german.count == 2 && !german.joined().lowercased().contains("you"), "\(german)")
        let english = try await lines(german: false, sections)
        #expect(english.count == 3 && english[1].hasSuffix("You."), "\(english)")
        let mixed = try await lines(german: true, [section("thank you", at: 1)])
        #expect(mixed.count == 1 && mixed[0].hasSuffix("thank you"))
    }
}
