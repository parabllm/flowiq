import FlowIQCore
import FlowIQLog
import Foundation
import Testing
@testable import FlowIQStore
@testable import FlowIQText

/// Shadow mode (22.11.): a probation variant never fires; after-runs confirm it or still it, the owner's click on
/// the proposal activates it. Then the term limits of the after-run. Invented words only, a scratch folder per test.
struct ShadowModeTests {
    typealias Rig = LexiconStoreTests.Rig
    typealias Loop = CorrectionLoopStoreTests

    static func variant(_ heard: String, context: [String] = [], _ status: VariantStatus = .probation,
                        word: Bool = true) -> HearingVariant {
        HearingVariant(id: "v-" + heard.replacing(" ", with: "-"), heard: heard.split(separator: " ").map(String.init),
                       context: context, status: status, origin: .userClick, replacesProtectedWord: word,
                       counters: Counters())
    }
    static func verdicts(_ variants: [HearingVariant], _ local: String, _ postRun: String,
                         status: EntryStatus = .confirmed) -> [Bool] {
        Shadow.judge([Loop.entry("Sorbal", status, variants: variants)], local: local, postRun: postRun)
            .map(\.confirmed)
    }
    static func stage(_ rig: Rig) async -> TextStage {
        TextStage(lexicon: await rig.lexicon.snapshot(),
                  protection: FrozenWordSet(german: ["der", "korb", "ist", "da", "voll", "im", "wagen"], english: []),
                  config: TextStageConfig())
    }

    // MARK: the pure judge

    @Test func theAfterRunConfirmsWhereItWritesTheTargetAndRefutesWhereItWritesTheHeardForm() {
        let korb = [Self.variant("korb")]
        #expect(Self.verdicts(korb, "der korb ist da", "der Sorbal ist da") == [true])
        #expect(Self.verdicts(korb, "der korb ist da", "Der Korb ist da.") == [false], "the service heard the word")
        #expect(Self.verdicts(korb, "der korb ist da", "der Topf ist da").isEmpty, "another wording says nothing")
        #expect(Self.verdicts(korb, "der Sorbal ist da", "der Sorbal ist da").isEmpty, "no heard form, no verdict")
        #expect(Self.verdicts(korb, "der korb und der korb", "der Sorbal und der Korb") == [true, false])
        #expect(Self.verdicts(korb, "Korb-Anbindung fehlt", "Sorbal-Anbindung fehlt") == [true], "a hyphen tail")
        #expect(Self.verdicts([Self.variant("sor ball")], "ein sor ball hier", "ein Sorbal hier") == [true])
        #expect(Self.verdicts([Self.variant("sor ball")], "ein sor ball hier", "ein sor Ball hier") == [false])
        #expect(Self.verdicts(korb, "der korb ist da", "der sor bal ist da") == [true], "the target in two words")
    }

    @Test func theJudgeKeepsTheContextAndLooksOnlyAtProbationVariantsOfConfirmedEntries() {
        let near = [Self.variant("zett", context: ["im"])]
        #expect(Self.verdicts(near, "wir sind im zett", "wir sind im Sorbal") == [true], "neighbour in an equal block")
        #expect(Self.verdicts(near, "wir sind im zett", "wir sind im Zett") == [false])
        #expect(Self.verdicts(near, "das zett ist da", "das Sorbal ist da").isEmpty, "without the neighbour: no hit")
        #expect(Self.verdicts([Self.variant("korb", .active)], "der korb", "der Sorbal").isEmpty)
        #expect(Self.verdicts([Self.variant("korb", .suspended)], "der korb", "der Korb").isEmpty)
        #expect(Self.verdicts([Self.variant("korb")], "der korb", "der Sorbal", status: .proposed).isEmpty)
    }

    @Test func aLongReplacedBlockSaysNothingAndAnEqualBlockIsReadWordByWord() {
        let korb = [Self.variant("korb")]
        let other = "ganz anderer Satz mit Sorbal und noch viel mehr"
        #expect(other.split(separator: " ").count > Shadow.block)
        #expect(Self.verdicts(korb, "korb", other).isEmpty, "no place to compare")
        #expect(Self.verdicts(korb, "erst Sorbal dann der korb hier", "erst Sorbal dann der Korb hier") == [false],
                "the target elsewhere in the same equal block confirms nothing")
        #expect(Self.verdicts(korb, "mein korb", "dein Sorbal") == [true], "a short replaced block counts as a whole")
    }

    @Test func dueNeedsThreeConfirmationsOnTwoDays() {
        #expect(Shadow.minConfirmations == 3 && Shadow.minDays == 2)
        #expect(Shadow.due(days: [4, 4, 5]) && Shadow.due(days: [1, 2, 3, 4]))
        #expect(!Shadow.due(days: [4, 4, 4]) && !Shadow.due(days: [4, 5]) && !Shadow.due(days: []))
    }

    // MARK: ledger and store

    @Test func threeConfirmingAfterRunsOnTwoDaysProposeTheVariantAndOnlyTheClickActivatesIt() async throws {
        let rig = try Rig()
        defer { rig.remove() }
        try await rig.lexicon.seed([Loop.entry("Sorbal", variants: [Self.variant("korb")])])
        let stage = await Self.stage(rig), none = OracleAnswers(known: [:])
        #expect(stage.process(Recognition(text: "der korb ist da"), answers: none).text == "der korb ist da")
        for (ref, day) in [("a", 1), ("a", 1), ("b", 1)] {
            try await rig.ledger.observe(local: "der korb ist da", postRun: "der Sorbal ist da", ref: ref, day: day,
                                         stage: stage)
        }
        #expect(await rig.ledger.suggestions().isEmpty, "two after-runs, one day; a repeated after-run counts once")
        try await rig.ledger.observe(local: "der korb ist voll", postRun: "der Sorbal ist voll", ref: "c", day: 1,
                                     stage: stage)
        #expect(await rig.ledger.suggestions().isEmpty, "three after-runs on one day")
        try await rig.ledger.observe(local: "korb ist da", postRun: "Sorbal ist da", ref: "d", day: 2, stage: stage)
        let shown = await rig.ledger.suggestions()
        #expect(shown.map(\.heard) == ["korb"] && shown.first?.target == "Sorbal" && shown.first?.realWord == true)
        #expect(shown.first?.label == "im Nachlauf bestätigt" && shown.first?.id == "v-korb")
        #expect(await Loop.status(rig) == ["v-korb": .probation], "never active without the click")
        let again = CorrectionLedger(lexicon: rig.lexicon, fs: rig.fs, log: rig.log)
        #expect(await again.suggestions().map(\.heard) == ["korb"], "the confirmations survive a restart")
        try await rig.ledger.accept(try #require(shown.first), context: [])
        #expect(await Loop.status(rig) == ["v-korb": .active])
        #expect(await rig.ledger.suggestions().isEmpty)
        let now = await rig.lexicon.stage()
        #expect(now.process(Recognition(text: "der korb ist da"), answers: none).text == "der Sorbal ist da")
        #expect(await rig.lexicon.entries().flatMap(\.hearingVariants).count == 1, "no second variant")
    }

    @Test func oneAfterRunThatWritesTheHeardFormSuspendsTheVariantForGood() async throws {
        let rig = try Rig()
        defer { rig.remove() }
        try await rig.lexicon.seed([Loop.entry("Sorbal", variants: [Self.variant("korb"),
                                                                    Self.variant("zett", context: ["im"])])])
        let stage = await Self.stage(rig)
        for (ref, day) in [("a", 1), ("b", 2)] {
            try await rig.ledger.observe(local: "der korb im zett", postRun: "der Sorbal im Sorbal", ref: ref,
                                         day: day, stage: stage)
        }
        try await rig.ledger.observe(local: "der korb ist da", postRun: "der Korb ist da", ref: "c", day: 3,
                                     stage: stage)
        #expect(await Loop.status(rig) == ["v-korb": .suspended, "v-zett": .probation])
        #expect(await rig.lexicon.reviewList().map(\.reason) == ["schatten"], "it shows on the list to check")
        #expect(await rig.lexicon.changeLog().last?.kind == "variant_suspended_schatten")
        for (ref, day) in [("d", 4), ("e", 5)] {
            try await rig.ledger.observe(local: "der korb im zett", postRun: "der Sorbal im Sorbal", ref: ref,
                                         day: day, stage: stage)
        }
        let shown = await rig.ledger.suggestions()
        #expect(shown.map(\.heard) == ["zett"], "the suspended one never comes back by itself")
        #expect(shown.first?.label == "im Nachlauf bestätigt, nur neben im")
        try await rig.ledger.accept(try #require(shown.first))
        let zett = try #require(await rig.lexicon.entries().first?.hearingVariants.last)
        #expect(zett.status == .active && zett.context == ["im"], "the click keeps the neighbour word")
    }

    @Test func rejectingOrProtectingAShadowProposalRetiresTheVariant() async throws {
        let rig = try Rig()
        defer { rig.remove() }
        try await rig.lexicon.seed([Loop.entry("Sorbal", variants: [Self.variant("korb"), Self.variant("wagen")])])
        let stage = await Self.stage(rig)
        for (ref, day) in [("a", 1), ("b", 2), ("c", 3)] {
            try await rig.ledger.observe(local: "der korb im wagen", postRun: "der Sorbal im Sorbal", ref: ref,
                                         day: day, stage: stage)
        }
        let shown = await rig.ledger.suggestions()
        #expect(shown.map(\.heard) == ["korb", "wagen"])
        try await rig.ledger.reject(shown[0])
        try await rig.ledger.protect(shown[1])
        #expect(await Loop.status(rig) == ["v-korb": .retired, "v-wagen": .retired])
        #expect(await rig.lexicon.familiarForms() == ["wagen"])
        #expect(await rig.ledger.suggestions().isEmpty)
    }

    /// Gap L3: the probation run counted how often a clicked real word occurs, not whether the rule was right.
    @Test func theProbationRunNoLongerPromotesAClickedRealWordByOccurrence() async throws {
        let rig = try Rig()
        defer { rig.remove() }
        try await rig.lexicon.seed([Loop.entry("Sorbal", variants: [Self.variant("korb"),
                                                                    Self.variant("zorbal", word: false)])])
        let history = [Loop.view("der korb und zorbal", day: 1, protected: ["der", "korb", "und"]),
                       Loop.view("zorbal im korb", day: 2, protected: ["im", "korb"])]
        #expect(Probation.evaluate(Self.variant("korb"), over: history) == .promote, "the pure verdict is unchanged")
        try await rig.lexicon.runProbation(over: history)
        #expect(await Loop.status(rig) == ["v-korb": .probation, "v-zorbal": .active])
        #expect(await rig.lexicon.reviewList().isEmpty, "the clicked real word is not stilled either")
    }

    // MARK: term limits (task 3)

    static func named(_ name: String, family: String? = nil) -> CanonEntry {
        var e = LexiconStoreTests.entry(name)
        e.family = family
        return e
    }

    /// The list is cut at 300 for recordings (owner 22.11., R-033); a dictation stays at 100.
    @Test func theTermListCanBeCutAtThreeHundredWithinTheLimitsPerTerm() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let fifty = String(repeating: "x", count: 50), fortyNine = String(repeating: "y", count: 49)
        var entries = (0..<350).map { Self.named(String(format: "Aaa%03d", $0)) }
        entries += [Self.named("Zeta", family: "f"), Self.named(fifty, family: "f"), Self.named(fortyNine, family: "f"),
                    Self.named("a b c d e f", family: "f"), Self.named("a b c d e", family: "f")]
        let long = CloudTerms.post(from: entries, limit: 300, now: now)
        #expect(CloudTerms.long == 300 && CloudTerms.short == 100, "R-033 and the 20 s billed above 100 terms")
        #expect(long.count == 300 && Set(long).count == 300)
        #expect(Array(long.prefix(4)) == ["Zeta", "a b c d e", fortyNine, "Aaa000"], "family first, then by name")
        #expect(!long.contains(fifty) && !long.contains("a b c d e f"), "under 50 characters, at most 5 words")
        #expect(CloudTerms.post(from: entries, now: now) == Array(long.prefix(100)), "the short list is its start")
    }

    actor Seen: PostProcessor {
        nonisolated let name = "test"
        var terms: [RecordingMode: Int] = [:]
        func process(_ job: PostJob) async throws -> PostTranscript {
            terms[job.mode] = job.terms.count
            return PostTranscript(segments: [PostSegment(start: 0, speaker: "A", text: "fertig")], speakersDetected: 1)
        }
    }

    @Test func aRecordingSendsTheLongListAndADictationTheShortOne() async throws {
        let rig = try AftercareReviewTests.Rig()
        defer { rig.remove() }
        let seen = Seen(), many = (0..<350).map { "Wort\($0)" }
        let aftercare = Aftercare(store: rig.store, queue: rig.queue, processor: seen,
                                  postEnabled: [.room: true, .dictation: true], confirmedTerms: { many })
        let live = try await rig.store.beginLive(kind: .room, startedAt: Date(), language: "de")
        await live.append(seconds: 2, speaker: "Anna", text: "ein Satz")
        let raw = rig.locations.raw.appending(path: "raum-lang.m4a")
        try Data(repeating: 1, count: 64).write(to: raw)
        try await aftercare.finish(live, durationSeconds: 30, rawAudio: raw)
        let job = DictationJob(id: "d1", audio: rig.root.appending(path: "d1.aac"), language: "de",
                               insertedText: "ein Satz", seconds: 3)
        await aftercare.dictationInserted(job)
        await aftercare.settle()
        #expect(await seen.terms == [.room: CloudTerms.long, .dictation: CloudTerms.short])
        _ = try await aftercare.redo(job)
        #expect(await seen.terms[.dictation] == CloudTerms.short)
    }
}
