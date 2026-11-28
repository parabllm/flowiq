import FlowIQCore
import FlowIQLog
import Foundation
import Synchronization
import Testing
@testable import FlowIQCloud

/// OpenRouter after-run (16.11.) against an artificial service: no network, no real key.
struct OpenRouterTests {
    typealias Keychain = PolicyGateTests.Keychain

    /// Answers by window start; records every request.
    final class Service: Sendable {
        let requests = Mutex<[URLRequest]>([])
        let answer: @Sendable (Double, Int) -> (Data, Int)  // window start, call number
        init(_ answer: @escaping @Sendable (Double, Int) -> (Data, Int)) { self.answer = answer }
        func send(_ r: URLRequest) async throws -> (Data, Int) {
            let n = requests.withLock { $0.append(r); return $0.count }
            let body = try #require(JSONSerialization.jsonObject(with: r.httpBody ?? Data()) as? [String: Any])
            let audio = (body["input_audio"] as? [String: Any])?["data"] as? String ?? ""
            let start = Double(String(decoding: Data(base64Encoded: audio) ?? Data(), as: UTF8.self)) ?? -1
            return answer(start, n)
        }
        func bodies() throws -> [[String: Any]] {
            try requests.withLock { $0 }.map {
                try #require(JSONSerialization.jsonObject(with: $0.httpBody ?? Data()) as? [String: Any])
            }
        }
    }

    static func json(_ object: Any) -> Data {
        do { return try JSONSerialization.data(withJSONObject: object) } catch { return Data() }
    }
    static func word(_ text: String, _ start: Double, _ speaker: String?) -> [String: Any] {
        var w: [String: Any] = ["word": text, "start": start, "end": start + 0.4, "type": "word"]
        if let speaker { w["speaker"] = speaker }
        return w
    }

    static let mai = OpenRouterModel(id: "microsoft/mai-transcribe-2", name: "MAI", usdPerHour: 0.1, words: true,
                                     speakers: true, format: "flac", hint: "")
    static func batch(_ service: Service, seconds: Double = 1_500, key: Bool = true, costs: UsageMeter? = nil,
                      allowed: Bool = true) throws -> OpenRouterBatch {
        let keys = CloudKeys(keychain: Keychain(), profile: .production, provider: .openRouter)
        if key { try keys.store("sk-or-test") }
        return OpenRouterBatch(keys: keys, speakerName: "Anna", badge: nil, permit: { _ in allowed },
                               send: { try await service.send($0) },
                               cut: { _, w, _ in (Data(String(w.lowerBound).utf8), seconds) },
                               catalog: OpenRouterModels.fallback + [mai], costs: costs)
    }

    static func job(_ mode: RecordingMode = .room, _ file: String = "raum.m4a") -> PostJob {
        PostJob(audio: [URL(filePath: "/nonexistent/\(file)")], language: "de", terms: ["Sorbal"], mode: mode)
    }

    @Test func theRequestFollowsTheDocumentedWireFormat() async throws {
        let service = Service { _, _ in (Self.json(["words": [Self.word("hallo", 1, "speaker_0")]]), 200) }
        _ = try await Self.batch(service, seconds: 30).run(Self.job(), model: "elevenlabs/scribe-v2")
        let r = try #require(service.requests.withLock { $0.first })
        #expect(r.url?.absoluteString == "https://openrouter.ai/api/v1/audio/transcriptions" && r.httpMethod == "POST")
        #expect(r.value(forHTTPHeaderField: "Authorization") == "Bearer sk-or-test")
        #expect(!(r.url?.absoluteString.contains("sk-or") ?? true), "the key never goes into the URL")
        let body = try #require(try service.bodies().first)
        #expect(body["model"] as? String == "elevenlabs/scribe-v2" && body["language"] as? String == "de")
        #expect(body["response_format"] as? String == "verbose_json")
        #expect(body["timestamp_granularities"] as? [String] == ["word"] && body["keyterms"] as? [String] == ["Sorbal"])
        #expect((body["input_audio"] as? [String: Any])?["format"] as? String == "m4a")
        let provider = try #require(body["provider"] as? [String: Any])
        #expect(provider["data_collection"] as? String == "deny" && provider["allow_fallbacks"] as? Bool == false)
        let options = (provider["options"] as? [String: Any])?["elevenlabs"] as? [String: Any]
        #expect(body["diarize"] as? Bool == true, "`diarize` is a field of the request itself (doc 16.11.)")
        #expect(options?["num_speakers"] as? Int == 8)
    }

    /// 22.11.: the term list may grow past 100 for ElevenLabs one day; this service has no documented limit and
    /// keeps the 100 it was run with, in the given order.
    @Test func atMostAHundredTermsGoToOpenRouter() async throws {
        let service = Service { _, _ in (Self.json(["words": [Self.word("hallo", 1, "speaker_0")]]), 200) }
        let terms = (0..<150).map { "Wort\($0)" }
        let job = PostJob(audio: [URL(filePath: "/nonexistent/raum.m4a")], language: "de", terms: terms, mode: .room)
        _ = try await Self.batch(service, seconds: 30).run(job, model: "elevenlabs/scribe-v2")
        #expect(OpenRouterBatch.termLimit == 100)
        #expect(try service.bodies().first?["keyterms"] as? [String] == Array(terms.prefix(100)))
    }

    /// The documented answer names a speaker as a number (`speaker`) or as `speaker_label`, not as `speaker_id`.
    @Test func speakersAsNumbersOrLabelsStayApart() async throws {
        let numbers = Service { _, _ in
            (Self.json(["words": [["word": "eins", "start": 1.0, "end": 1.4, "speaker": 0],
                                  ["word": "zwei", "start": 2.0, "end": 2.4, "speaker": 1],
                                  ["word": "drei", "start": 3.0, "end": 3.4, "speaker_label": "speaker_7"]]]), 200)
        }
        let result = try await Self.batch(numbers, seconds: 30).run(Self.job(), model: "elevenlabs/scribe-v2")
        #expect(result.segments.map(\.speaker) == ["speaker_0", "speaker_1", "speaker_2"], "numbered in order")
    }

    /// 400 and 422 end the job at once with the answer's reason; a second try of the same request cannot help.
    @Test func aRefusedRequestIsNotTriedAgain() async throws {
        let service = Service { _, _ in (Self.json(["error": ["code": 400, "message": "unknown format"]]), 400) }
        await #expect(throws: PostFailure.rejected("400 400 unknown format")) {
            try await Self.batch(service).run(Self.job(), model: "elevenlabs/scribe-v2")
        }
        #expect(service.requests.withLock { $0.count } == 1)
    }

    /// 1,500 s give two pieces, windows 0..<610 and 590..<1500; the overlap words come twice, once each piece keeps;
    /// the second piece calls the same voice "speaker_1", matched back over the overlap.
    @Test func piecesMergeWithoutDoublingAndSpeakersFollowTheOverlap() async throws {
        let service = Service { start, _ in
            let words = start == 0
                ? [Self.word("eins", 100, "speaker_0"), Self.word("naht", 595, "speaker_0"),
                   Self.word("zwei", 605, "speaker_0")]
                : [Self.word("naht", 5, "speaker_1"), Self.word("zwei", 15, "speaker_1"),
                   Self.word("drei", 400, "speaker_1")]
            return (Self.json(["words": words]), 200)
        }
        let result = try await Self.batch(service).run(Self.job(), model: "elevenlabs/scribe-v2")
        #expect(service.requests.withLock { $0.count } == 2)
        // since 22.11. a silence starts a new contribution, so the four words (minutes apart) are four lines
        #expect(result.segments.map(\.text) == ["eins", "naht", "zwei", "drei"])
        #expect(result.segments.map(\.start) == [100, 595, 605, 990])
        #expect(result.speakersDetected == 1 && result.segments.allSatisfy { $0.speaker == "speaker_0" })
        #expect(result.source == "openrouter/elevenlabs/scribe-v2")
    }

    @Test func aPieceThatFailsTwiceIsMarkedTheRestStays() async throws {
        let service = Service { start, _ in
            start == 0 ? (Self.json(["words": [Self.word("eins", 100, "speaker_0")]]), 200) : (Data(), 500)
        }
        let result = try await Self.batch(service).run(Self.job(), model: "elevenlabs/scribe-v2")
        #expect(service.requests.withLock { $0.count } == 3, "one try for the first, two for the failing piece")
        #expect(result.segments.map(\.text) == ["eins", "[Abschnitt 00:10:00 bis 00:25:00 nicht erkannt]"])
        let all = Service { _, _ in (Data(), 500) }
        await #expect(throws: PostFailure.piecesFailed) { try await Self.batch(all).run(Self.job(), model: "x") }
    }

    @Test func aModelWithoutWordTimesOrSpeakersGivesOneSpeakerPerPiece() async throws {
        let service = Service { start, _ in (Self.json(["text": start == 0 ? "erster teil" : "zweiter teil"]), 200) }
        let costs = UsageMeter(folder: FileManager.default.temporaryDirectory.appending(path: "flowiq-or-\(UUID())"),
                               fs: SafeFS(confinedTo: FileManager.default.temporaryDirectory))
        let result = try await Self.batch(service, costs: costs).run(Self.job(), model: "elevenlabs/scribe-v2")
        // since 22.11. each piece is its own line with its own start (a contribution ends after a minute at most)
        #expect(result.segments.map(\.text) == ["erster teil", "zweiter teil"] && result.speakersDetected == 1)
        #expect(result.segments.map(\.start) == [0, 590])
        #expect(result.segments.map(\.speaker) == ["Raum", "Raum"], "a model without speakers names the track")
        let expected = 0.2196 * (610 + 910) / 3600  // catalog price per hour, windows 0..<610 and 590..<1500
        #expect(abs(await costs.costUSD("openrouter") - expected) < 1e-9)
    }

    @Test func noSendingWithoutKeyOrSwitch() async throws {
        let service = Service { _, _ in (Data(), 200) }
        await #expect(throws: PostFailure.keyMissing) {
            try await Self.batch(service, key: false).run(Self.job(), model: "elevenlabs/scribe-v2")
        }
        await #expect(throws: PostFailure.notAllowed) {
            try await Self.batch(service, allowed: false).run(Self.job(), model: "elevenlabs/scribe-v2")
        }
        #expect(service.requests.withLock { $0.isEmpty })
        #expect(throws: CloudGateError.self) {
            try CloudGate.batchService(profile: .development, order: nil,
                                              pieces: { _, _, _ in (Data(), 0) })
        }
    }

    /// Auto: ElevenLabs without its key falls back to OpenRouter; OpenRouter alone needs its own key.
    @Test func autoFallsBackToOpenRouterAndThePolicyPicksTheService() async throws {
        let service = Service { _, _ in (Self.json(["words": [Self.word("hallo", 1, "speaker_0")]]), 200) }
        let keychain = Keychain()
        try CloudKeys(keychain: keychain, profile: .production, provider: .openRouter).store("sk-or-test")
        let elevenLabs = ElevenLabsBatch(keys: CloudKeys(keychain: keychain, profile: .production),
                                         permit: { _ in true })
        var settings = Settings.defaults(for: .production)
        settings[.room] = ModeConfig(live: .appleLocal, post: .elevenLabs, language: .de)
        for (service2, hasKey, orKey, expected) in [(PostService.auto, true, true, PostService.auto),
                                                     (.auto, false, true, .openRouter),
                                                     (.openRouter, true, false, nil)] {
            settings.postService = service2
            let policy = CloudPolicy(settings: settings, hasKey: hasKey, openRouterKey: orKey)
            #expect(policy.service == expected)
        }
        settings.postService = .auto
        let policy = CloudPolicy(settings: settings, hasKey: true, openRouterKey: true)
        let post = CloudPost(elevenLabs: elevenLabs, openRouter: try Self.batch(service, seconds: 30),
                             policy: { policy }, log: nil)
        let result = try await post.process(Self.job())
        #expect(result.source == "openrouter/elevenlabs/scribe-v2" && service.requests.withLock { $0.count } == 1)
        let off = CloudPost(elevenLabs: elevenLabs, openRouter: try Self.batch(service, seconds: 30),
                            policy: { [settings] in CloudPolicy(settings: settings, hasKey: false) }, log: nil)
        await #expect(throws: PostFailure.notAllowed) { try await off.process(Self.job()) }
    }

    @Test func eachModelGetsItsUploadFormatAndTheCatalogLoads() async throws {
        let service = Service { _, _ in (Self.json(["words": [Self.word("hallo", 1, "speaker_0")]]), 200) }
        _ = try await Self.batch(service, seconds: 30).run(Self.job(), model: "microsoft/mai-transcribe-2")
        #expect((try service.bodies().first?["input_audio"] as? [String: Any])?["format"] as? String == "flac")
        let file = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appending(path: "Resources/Cloud/openrouter-modelle.json")
        let list = OpenRouterModels.load(file)
        #expect(list.map(\.id).sorted() == ["elevenlabs/scribe-v2", "microsoft/mai-transcribe-2",
                                            "moondream/parakeet-ultra", "x-ai/grok-stt-2.0"])
        #expect(OpenRouterModels.load(nil) == OpenRouterModels.fallback)
    }

    /// 22.11.: a call's microphone words arrive before the desktop words. Grouped in arrival order the whole
    /// microphone track was one line at its first second (one line of 28,188 characters in a call of 50 min).
    @Test func contributionsFollowTheTimeNotTheOrderOfArrival() {
        func w(_ at: Double, _ who: String, _ text: String) -> OpenRouterBatch.Word { (at, at + 0.4, who, text) }
        let far = "Gegenseite (speaker_0)", third = "Gegenseite (speaker_1)"
        let mic = [w(1, "Anna", "guten"), w(1.5, "Anna", "Tag."), w(20, "Anna", "ja"), w(20.5, "Anna", "gern.")]
        let desktop = [w(5, far, "hallo"), w(5.5, far, "Anna."), w(30, third, "danke.")]
        let t = PostTranscript.grouped(mic + desktop, source: "test")
        #expect(t.segments.map(\.text) == ["guten Tag.", "hallo Anna.", "ja gern.", "danke."])
        #expect(t.segments.map(\.start) == [1, 5, 20, 30] && t.speakersDetected == 3)
        #expect(t.segments.map(\.speaker) == ["Anna", far, "Anna", third])
    }

    /// One voice without a change of speaker (room without labels, dictation) was always one single line.
    @Test func aPauseOrALongContributionStartsANewLine() {
        let quiet: [OpenRouterBatch.Word] = [(0, 0.4, "Raum", "eins"), (1.8, 2.2, "Raum", "zwei"),
                                             (3.8, 4.2, "Raum", "drei")]
        #expect(PostTranscript.grouped(quiet, source: "t").segments.map(\.text) == ["eins zwei", "drei"],
                "1.4 s of silence stay together, 1.6 s part")
        let talk: [OpenRouterBatch.Word] = (0..<100).map {  // a word a second, every tenth ends a sentence
            (Double($0), Double($0) + 0.9, "Raum", $0 % 10 == 9 ? "Ende." : "wort")
        }
        #expect(PostTranscript.grouped(talk, source: "t").segments.map(\.start) == [0, 30, 60, 90],
                "the first sentence end past 30 s")
        let endless = talk.map { ($0.start, $0.end, $0.speaker, "wort") }
        #expect(PostTranscript.grouped(endless, source: "t").segments.map(\.start) == [0, 60], "60 s at the latest")
    }

    /// 22.11.: a room recording is a microphone file; it was sent with `num_speakers` but `diarize: false` and
    /// refused (400 "num_speakers requires diarize: true"). The number of speakers only goes with `diarize`.
    @Test func onlyASeparatedRoomNamesItsNumberOfSpeakers() async throws {
        let service = Service { _, _ in (Self.json(["words": [Self.word("hallo", 1, "speaker_0")]]), 200) }
        var voices: [String] = []
        for (mode, file) in [(RecordingMode.room, "mikrofon.m4a"), (.dictation, "diktat.aac"),
                             (.call, "mikrofon.m4a"), (.call, "desktop.m4a"), (.device, "rekorder.m4a")] {
            let batch = try Self.batch(service, seconds: 30)
            voices += try await batch.run(Self.job(mode, file), model: "elevenlabs/scribe-v2").segments.map(\.speaker)
        }
        #expect(voices == ["speaker_0", "Anna", "Anna", "Gegenseite (speaker_0)", "speaker_0"])
        let sent = try service.bodies().map { body -> [Int] in
            let provider = body["provider"] as? [String: Any], options = provider?["options"] as? [String: Any]
            let speakers = (options?["elevenlabs"] as? [String: Any])?["num_speakers"] as? Int
            return [body["diarize"] as? Bool == true ? 1 : 0, speakers ?? 0]
        }
        #expect(sent == [[1, 8], [0, 0], [0, 0], [1, 0], [1, 0]])
    }

    /// A 200 that carries an error instead of a transcript is a failed piece, not an empty result (which would
    /// leave the job stuck after three of them); used-up credits (401 with the word) pause it as quota.
    @Test func anErrorInsideA200IsAFailedPieceAndUsedUpCreditsAreQuota() async throws {
        let wrapped = Service { _, _ in (Self.json(["error": ["code": 502, "message": "provider error"]]), 200) }
        await #expect(throws: PostFailure.piecesFailed) {
            try await Self.batch(wrapped, seconds: 30).run(Self.job(), model: "elevenlabs/scribe-v2")
        }
        #expect(wrapped.requests.withLock { $0.count } == 2, "tried twice like any failed piece")
        let broke = Service { _, _ in (Self.json(["error": ["code": 401, "message": "quota_exceeded"]]), 401) }
        await #expect(throws: PostFailure.quotaExhausted) {
            try await Self.batch(broke, seconds: 30).run(Self.job(), model: "elevenlabs/scribe-v2")
        }
    }
}
