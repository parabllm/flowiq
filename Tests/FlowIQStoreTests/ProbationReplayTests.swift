import FlowIQCore
import FlowIQLog
import Foundation
import Testing
@testable import FlowIQStore
@testable import FlowIQText

/// Replay over a private copy of a real lexicon and journal (24.11.): runs only when FLOWIQ_REPLAY_DIR names a
/// folder with `lexikon/` and `diktate/`. A growing history as on real days, once with the old full run, once
/// incrementally; rulings are compared at every step, results and times land in the folder `FLOWIQ_REPLAY_OUT`.
struct ProbationReplayTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["FLOWIQ_REPLAY_DIR"] != nil))
    func replayOverACopyOfRealData() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let dir = env["FLOWIQ_REPLAY_DIR"], let name = env["FLOWIQ_REPLAY_OUT"] else { return }
        let source = URL(fileURLWithPath: dir), fm = FileManager.default, out = source.appending(path: name)
        let tmp = fm.temporaryDirectory.appending(path: "flowiq-replay-\(UUID().uuidString)")
        let support = tmp.appending(path: "FlowIQ")
        try fm.createDirectory(at: support, withIntermediateDirectories: true)
        try fm.createDirectory(at: out, withIntermediateDirectories: true)
        try fm.copyItem(at: source.appending(path: "lexikon"), to: support.appending(path: "lexikon"))
        try fm.copyItem(at: source.appending(path: "diktate"), to: support.appending(path: "diktate"))
        defer { do { try fm.removeItem(at: tmp) } catch { Issue.record("cleanup: \(error)") } }
        let fs = SafeFS(confinedTo: tmp), log = EventLog(directory: tmp.appending(path: "protokoll"), fs: fs)
        let fixed = Date(timeIntervalSince1970: 1_795_480_000)
        let store = LexiconStore(folder: support.appending(path: "lexikon"), fs: fs, log: log, now: { fixed })
        let journal = DictationJournal(paths: Paths(profile: .production, applicationSupport: tmp), fs: fs, log: log)
        let clock = ContinuousClock(), encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        var lines: [String] = [], views: [JournalView] = [], step = 0
        lines.append("views: \(await clock.measure { views = await journal.views() })  n=\(views.count)")
        lines.append("stage build: \(await clock.measure { _ = await store.stage() })")
        lines.append("stage current: \(await clock.measure { _ = await store.current() })")
        for n in [600, 800, 900, 1000, 1050, 1090, views.count, views.count] {
            let part = Array(views.prefix(n)), entries = await store.entries()
            var old: [Ruling] = [], fresh: [Ruling] = [], none = ProbationMemory()
            let slow = clock.measure { old = OldProbation.rulings(entries, over: part) }
            let full = clock.measure { fresh = Probation.rulings(entries, over: part, memory: &none) }
            #expect(fresh == old, "full run through the evidence, \(n) dictations")
            let kinds = Dictionary(grouping: old) { "\($0.variant.status) \($0.verdict)" }.mapValues(\.count)
            lines.append("  verdicts: \(kinds.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" })")
            let quick = try await clock.measure { try await store.runProbation(over: part) }
            lines.append("\(part.count) dictations: old full \(slow), new full \(full), incremental \(quick)")
            step += 1
            try encoder.encode(await store.entries()).write(to: out.appending(path: "entries-\(step).json"))
            try encoder.encode(await store.reviewList()).write(to: out.appending(path: "review-\(step).json"))
            try encoder.encode(await store.changeLog()).write(to: out.appending(path: "changes-\(step).json"))
        }
        let all = views, busy = Task { try await store.runProbation(over: all, fresh: true) }  // seconds of counting
        var worst = Duration.zero, asked = 0
        while asked < 200 {  // meanwhile the store answers: what a settings window or a click would wait
            worst = max(worst, await clock.measure { _ = await store.entries() })
            worst = max(worst, await clock.measure { _ = await store.current() })
            try await Task.sleep(for: .milliseconds(5))
            asked += 1
        }
        try await busy.value
        lines.append("longest answer of the store while a full run counts (\(asked) questions): \(worst)")
        let candidates = CandidateDetector(lexicon: await store.snapshot())
        lines.append("views classified: \(await clock.measure { views = await journal.views(classified: true) })")
        lines.append("candidates: \(clock.measure { _ = candidates.candidates(in: views) })")
        try Data(lines.joined(separator: "\n").utf8).write(to: out.appending(path: "zeiten.txt"))
    }
}
