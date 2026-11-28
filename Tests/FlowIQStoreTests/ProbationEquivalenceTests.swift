import FlowIQCore
import FlowIQLog
import Foundation
import Synchronization
import Testing
@testable import FlowIQStore
@testable import FlowIQText

/// The probation of 23.11. word for word, kept here as the yardstick: it read the whole history for every variant
/// on every run. The run of 24.11. keeps evidence per variant and must say the same in every case.
enum OldProbation {
    static func evaluate(_ v: HearingVariant, over history: [JournalView], target: String? = nil,
                         proven: Bool = false) -> ProbationVerdict {
        if v.status == .retired { return .retire }
        if v.status == .suspended { return .suspend }
        var hits = 0, dictations = 0, offered = false
        for j in history {
            let n = fits(v, j)
            guard n > 0 else { continue }
            if v.status == .active, j.rejectedInterventions > 0, j.variants?.contains(v.id) ?? true {
                return j.interventionCount > 1 ? .suspend : .retire
            }
            let clicked = v.origin == .userClick && v.replacesProtectedWord
            if !clicked, v.heard.contains(where: j.protectedForms.contains) { return .reject }
            (hits, dictations) = (hits + n, dictations + 1)
            offered = offered || target.map { t in j.alternatives.contains { Probation.spells($0, t) } } == true
        }
        let enough = hits >= Probation.minHits && dictations >= Probation.minDictations
        return enough || hits > 0 && !v.replacesProtectedWord && (proven || offered) ? .promote : .keepProbation
    }
    static func fits(_ v: HearingVariant, _ j: JournalView) -> Int {
        let pieces = Pieces.split(j.recognizerText)
        return pieces.indices.filter { LexiconIndex.fits(v, pieces, $0) }.count
    }
    /// The loop of the old `LexiconStore.runProbation`, with what it handed to its switch as the result.
    static func rulings(_ entries: [CanonEntry], over history: [JournalView]) -> [Ruling] {
        entries.filter { $0.status == .confirmed }.flatMap { entry in
            let seen = Dictionary(entry.hearingVariants.map { v in
                (v.id, history.indices.filter { fits(v, history[$0]) > 0 })
            }) { a, _ in a }
            let pooled = entry.hearingVariants.filter { !$0.replacesProtectedWord && $0.status != .suspended
                && $0.status != .retired }.flatMap { seen[$0.id] ?? [] }
            let proven = CorrectionRules.proven(entry)
                || pooled.count >= Probation.minHits && Set(pooled).count >= Probation.minDictations
            return entry.hearingVariants.map { v in
                let mine = seen[v.id, default: []].map { history[$0] }
                return Ruling(entry: entry.id, variant: v, verdict: evaluate(v, over: mine, target: entry.canonical,
                                                                             proven: proven), days: mine.map(\.day))
            }
        }
    }
}

/// 24.11.: probation off the dictation's way. Old full run against the incremental one, the stage without the actor.
struct ProbationEquivalenceTests {
    typealias Rig = LexiconStoreTests.Rig
    struct Dice: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state >> 11 | state << 53
        }
    }
    static func variant(_ id: String, _ heard: [String], _ status: VariantStatus, _ origin: VariantOrigin = .corpus,
                        word: Bool = false, context: [String] = []) -> HearingVariant {
        HearingVariant(id: id, heard: heard, context: context, status: status, origin: origin,
                       replacesProtectedWord: word, counters: Counters(lastAppliedAt: Date(timeIntervalSince1970: 0)))
    }
    static func entry(_ name: String, _ variants: [HearingVariant], _ status: EntryStatus = .confirmed) -> CanonEntry {
        var e = LexiconStoreTests.entry(name, status)
        e.hearingVariants = variants
        return e
    }
    /// Invented targets with every kind of variant: probation, active, context, the owner's real word, stilled ones.
    static func lexicon() -> [CanonEntry] {
        [entry("Sorbal", [variant("v1", ["zorbal"], .probation), variant("v2", ["sorbel"], .active),
                          variant("v3", ["sor", "ball"], .probation, .nearMiss)]),
         entry("Korbin", [variant("v4", ["korb"], .probation), variant("v6", ["korbim"], .probation, .userClick),
                          variant("v5", ["korb"], .active, .userClick, word: true, context: ["ein"])]),
         entry("Velmor", [variant("v7", ["felmor"], .active), variant("v8", ["wellmohr"], .suspended),
                          variant("v9", ["velmohr"], .retired), variant("v10", ["mor"], .probation, word: true),
                          variant("v15", ["mor"], .active, word: true, context: ["dann"])]),
         entry("Tarnek", [variant("v11", ["tarneck"], .probation)]),
         entry("Dornax", [variant("v12", ["dornacks"], .probation)], .proposed),
         entry("Zumpf", [variant("v13", ["zumf"], .active, context: ["iq"]), variant("v14", ["sumpf"], .probation)])]
    }
    static let heard = ["zorbal", "sorbel", "sor ball", "korb", "korbim", "felmor", "wellmohr", "velmohr", "mor",
                        "tarneck", "tarnik", "dornacks", "zumf", "sumpf"]
    static let filler = ["wir", "sehen", "das", "ist", "gut", "heute", "ein", "und", "hier", "iq", "dann"]
    /// Artificial dictations: heard forms between filler words, protected hits, undos, offered targets.
    static func history(_ count: Int, _ dice: inout Dice) -> [JournalView] {
        (0..<count).map { i in
            var words = (0..<Int.random(in: 2...5, using: &dice)).map { _ in filler.randomElement(using: &dice) ?? "" }
            for _ in 0..<Int.random(in: 0...2, using: &dice) {
                words.insert(heard.randomElement(using: &dice) ?? "", at: Int.random(in: 0...words.count, using: &dice))
            }
            let words2 = words.filter { ["korb", "mor", "sumpf"].contains($0) }
            let real = Set(words2.filter { _ in Int.random(in: 0..<5, using: &dice) < 2 })
            let undone = Int.random(in: 0..<25, using: &dice) == 0 ? Int.random(in: 1...2, using: &dice) : 0
            let only = ["v2", "v5", "v7", "v13", "v15"].filter { _ in Bool.random(using: &dice) }
            let offer = [["Tarnek kommt"], ["das Sorbal"], ["Korb in"], []].randomElement(using: &dice) ?? []
            return JournalView(day: i / 4, recognizerText: words.joined(separator: " "), protectedForms: real,
                               rejectedInterventions: undone, interventionCount: Int.random(in: 1...2, using: &dice),
                               alternatives: Int.random(in: 0..<4, using: &dice) == 0 ? offer : [],
                               variants: Bool.random(using: &dice) ? nil : only)
        }
    }

    @Test func theNewVerdictIsTheOldOneForEveryVariantAndHistory() {
        var kinds = Set<ProbationVerdict>()
        for seed in 1...300 {
            var dice = Dice(state: UInt64(seed))
            let history = Self.history(40, &dice)
            for v in Self.lexicon().flatMap(\.hearingVariants) {
                for proven in [false, true] {
                    let old = OldProbation.evaluate(v, over: history, target: "Tarnek", proven: proven)
                    #expect(Probation.evaluate(v, over: history, target: "Tarnek", proven: proven) == old)
                    kinds.insert(old)
                }
            }
        }
        #expect(kinds == [.promote, .keepProbation, .reject, .retire, .suspend], "every verdict occurred")
    }

    @Test func incrementalRulingsAreTheOldFullRunThroughAdditionsAndChanges() {
        var promoted = 0, rejected = 0, stilled = 0
        for seed in 1...40 {
            var dice = Dice(state: UInt64(seed) &* 977)
            var all = Self.history(90, &dice), entries = Self.lexicon(), memory = ProbationMemory(), before = 0
            func check(_ count: Int, read: Int?, _ note: String) {
                let history = Array(all.prefix(count)), old = OldProbation.rulings(entries, over: history)
                let new = Probation.rulings(entries, over: history, memory: &memory)
                #expect(new == old, "seed \(seed), \(note)")
                if let read { #expect(memory.read == read, "seed \(seed), \(note): dictations read") }
                promoted += old.filter { $0.variant.status == .probation && $0.verdict == .promote }.count
                rejected += old.filter { $0.verdict == .reject }.count
                stilled += old.filter { $0.variant.status == .active && [.retire, .suspend].contains($0.verdict) }.count
                before = count
            }
            check(30, read: 30, "first run reads everything")
            check(30, read: 0, "nothing new")
            check(37, read: 7, "only the new dictations")
            entries[3].hearingVariants.append(Self.variant("v16", ["tarnik"], .probation, .userClick))
            check(41, read: 41, "a new variant is counted once over everything")
            check(48, read: 7, "and from then on like the others")
            entries[0].hearingVariants[1].status = .suspended  // the target is no longer proven by it
            entries[1].hearingVariants[0].status = .active
            check(55, read: 7, "a status needs no new reading, the verdict follows from the evidence")
            entries[5].hearingVariants[0].context = ["iq", "heute"]
            check(60, read: 60, "a changed context")
            entries[3].canonical = "Tarneck"  // what the recognizer offered counts for the spelling of the target
            check(64, read: 64, "a changed target")
            let j = all[5]  // an undo that arrives later for an old dictation
            all[5] = JournalView(day: j.day, recognizerText: j.recognizerText, protectedForms: j.protectedForms,
                                 rejectedInterventions: 1, interventionCount: 1, alternatives: j.alternatives)
            check(70, read: 70, "an old dictation changed")
            check(76, read: 6, "incremental again")
            all.remove(at: 11)  // "Verlauf löschen"
            check(80, read: 80, "a dictation is gone")
            entries[2].status = .retired
            entries.append(Self.entry("Belnar", [Self.variant("v17", ["sumpf"], .active)]))
            check(89, read: 89, "an entry retired, another one new")
            check(89, read: 0, "and nothing new at the end")
            #expect(before == 89 && all.count == 89)
        }
        #expect(promoted > 40 && rejected > 40 && stilled > 40, "\(promoted) \(rejected) \(stilled)")
    }

    /// What two stores must share after the same steps; variant ids are random per store, so forms stand for them.
    static func shape(_ store: LexiconStore) async -> [String] {
        let entries = await store.entries()
        let name = { (id: String?) in entries.flatMap(\.hearingVariants).first { $0.id == id }.map {
            "\($0.heard) \($0.context)" } ?? "-" }
        return entries.flatMap { e in e.hearingVariants.map {
            "\(e.canonical) \($0.heard) \($0.context) \($0.status) \($0.counters)" } }
            + (await store.reviewList()).map { "review \($0.entryID) \(name($0.variantID)) \($0.reason)" }
            + (await store.changeLog()).map { "change \($0.kind) \($0.entryID) \(name($0.variantID))" }
    }

    @Test func aStoreRunningIncrementallyEndsLikeOneRunningInFull() async throws {
        for seed in [3, 11, 29, 41] {
            let full = try Rig(), step = try Rig()
            defer { full.remove(); step.remove() }
            var dice = Dice(state: UInt64(seed))
            let all = Self.history(120, &dice)
            for rig in [full, step] { try await rig.lexicon.seed(Self.lexicon()) }
            var cuts = [25, 25, 40, 55, 70, 85, 100, 120, 120]
            while !cuts.isEmpty {
                let history = Array(all.prefix(cuts.removeFirst()))
                try await full.lexicon.runProbation(over: history, fresh: true)
                try await step.lexicon.runProbation(over: history)
                #expect(await Self.shape(step.lexicon) == Self.shape(full.lexicon), "seed \(seed), \(history.count)")
                for rig in [full, step] where cuts.count == 6 {  // clicks between two runs
                    try await rig.lexicon.apply(.addVariant(entry: "e-tarnek", heard: ["tarnik"], status: .probation))
                    try await rig.lexicon.apply(.addVariant(entry: "e-zumpf", heard: ["mor"], status: .active,
                                                            protectedWord: true, context: ["hier"]))
                    try await rig.lexicon.apply(.setVariant(entry: "e-velmor", variant: "v8", status: .active,
                                                            reason: "wieder"))
                }
            }
            #expect(await step.lexicon.lastProbation() != nil)
        }
    }

    final class Latch: Sendable {
        let armed = Mutex(false), entered = Mutex(false), done = Mutex(false), gate = DispatchSemaphore(value: 0)
        func now() -> Date {
            if armed.withLock({ $0 }) {
                armed.withLock { $0 = false }
                entered.withLock { $0 = true }
                gate.wait()
            }
            return Date(timeIntervalSince1970: 1_000_000)
        }
    }

    @Test func aDictationGetsItsStageWhileProbationHoldsTheStore() async throws {
        let rig = try Rig(), latch = Latch()
        defer { rig.remove() }
        let store = LexiconStore(folder: rig.lexicon.folder, fs: rig.fs, log: rig.log, now: { latch.now() })
        try await store.seed(Self.lexicon())
        var dice = Dice(state: 5)
        let history = Self.history(60, &dice), primed = await store.stage()
        latch.armed.withLock { $0 = true }
        let run = Task { try await store.runProbation(over: history) }
        while !latch.entered.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(2)) }
        let behind = Task {  // anything that needs the actor waits until the probation step is through
            _ = await store.entries()
            latch.done.withLock { $0 = true }
        }
        let clock = ContinuousClock(), asked = clock.now, stage = await store.current(), waited = clock.now - asked
        #expect(stage.lexicon.version == primed.lexicon.version, "the stage built last")
        #expect(stage.process(Recognition(text: "ein korb hier"), answers: OracleAnswers(known: [:])).text
            == "ein Korbin hier")
        #expect(waited < .milliseconds(500), "no wait for the actor: \(waited)")
        try await Task.sleep(for: .milliseconds(150))
        #expect(!latch.done.withLock { $0 }, "the store itself is still held")
        latch.gate.signal()
        try await run.value
        await behind.value
        #expect(await store.current().lexicon.version > primed.lexicon.version, "the result is published")
    }

    @Test func aChangeIsInTheStageOfTheNextDictationAndTheRunIsLogged() async throws {
        let rig = try Rig()
        defer { rig.remove() }
        try FileManager.default.createDirectory(at: rig.root.appending(path: "protokoll"),
                                                withIntermediateDirectories: true)
        try await rig.lexicon.seed([Self.entry("Sorbal", [])])
        let none = OracleAnswers(known: [:]), text = Recognition(text: "der korb ist da")
        #expect(await rig.lexicon.current().process(text, answers: none).text == "der korb ist da")
        try await rig.lexicon.apply(.addVariant(entry: "e-sorbal", heard: ["korb"], status: .active,
                                                protectedWord: true))
        #expect(await rig.lexicon.current().process(text, answers: none).text == "der Sorbal ist da")
        #expect(await rig.lexicon.current().lexicon.version == rig.lexicon.snapshot().version)
        var dice = Dice(state: 9)
        let history = Self.history(23, &dice)
        try await rig.lexicon.runProbation(over: Array(history.prefix(20)))
        try await rig.lexicon.runProbation(over: history)
        await rig.log.flush()
        let log = try String(contentsOf: rig.root.appending(path: "protokoll/ereignisse.ndjson"), encoding: .utf8)
        let runs = try log.split(separator: "\n").compactMap { line -> [String: Any]? in
            try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any]
        }.filter { $0["kind"] as? String == "probation_run" }
        #expect(runs.map { $0["new"] as? Int } == [20, 3] && runs.map { $0["dictations"] as? Int } == [20, 23])
        #expect(runs.allSatisfy { ($0["ms"] as? Double ?? -1) >= 0 })
    }
}
