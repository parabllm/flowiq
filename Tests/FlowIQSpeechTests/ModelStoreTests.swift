// The speech model's state as Einrichten, menu and dictation see it (28.11.): read, loaded with a visible share,
// never taken for installed without a look. An artificial inventory and clock, no Apple model, no network.
import FlowIQAudio
import FlowIQText
import Foundation
import Synchronization
import Testing
@testable import FlowIQSpeech

private final class Inventory: ModelInventory, Sendable {
    struct Failed: Error {}
    let now = Mutex(ContinuousClock.now), status = Mutex(ModelState.downloadable), installs = Mutex(0)
    /// What an install does: shares with the time that passes before each, then the status it leaves.
    let script = Mutex<(steps: [(after: Duration, share: Double)], asked: Bool, end: ModelState, fails: Bool)>(
        ([], true, .installed, false))
    let gate = Mutex<CheckedContinuation<Void, Never>?>(nil), waits = Mutex(false)
    /// `holdNext`: the next status answer is read at once but delivered only after `release()` (a slow look).
    let held = Mutex<CheckedContinuation<Void, Never>?>(nil), holdNext = Mutex(false), reads = Mutex(0)
    func state(_ language: RecordingLanguage) async -> ModelState {
        let answer = status.withLock { $0 }
        reads.withLock { $0 += 1 }
        if holdNext.withLock({ defer { $0 = false }; return $0 }) {
            await withCheckedContinuation { c in held.withLock { $0 = c } }
        }
        return answer
    }
    func release() { held.withLock { $0?.resume(); $0 = nil } }
    func install(_ language: RecordingLanguage, every: Duration,
                 progress: @escaping @Sendable (Double) async -> Void) async throws -> Bool {
        installs.withLock { $0 += 1 }
        let s = script.withLock { $0 }
        for step in s.steps {
            now.withLock { $0 += step.after }
            await progress(step.share)
        }
        if waits.withLock({ $0 }) {
            await withTaskCancellationHandler {
                await withCheckedContinuation { c in gate.withLock { $0 = c } }
            } onCancel: { self.open() }
            if Task.isCancelled { throw CancellationError() }
        }
        if s.fails { throw Failed() }
        if s.asked { status.withLock { $0 = s.end } }
        return s.asked
    }
    func open() { gate.withLock { $0?.resume(); $0 = nil } }
}

struct ModelStoreTests {
    private func store(_ inventory: Inventory) -> ModelStore {
        ModelStore(inventory: inventory, every: .milliseconds(250), stall: .seconds(30),
                   now: { inventory.now.withLock { $0 } })
    }
    /// Every state of the German model the store reports, in order.
    private func watch(_ store: ModelStore) async -> SeenBox {
        let box = SeenBox()
        await store.observe { box.add(store.states[.de]) }
        return box
    }
    final class SeenBox: Sendable {
        let list = Mutex<[ModelState]>([])
        func add(_ state: ModelState?) { if let state { list.withLock { $0.append(state) } } }
        var all: [ModelState] { list.withLock { $0 } }
    }

    @Test func aDownloadShowsItsShareThrottledAndEndsInstalled() async {
        let inventory = Inventory(), store = store(inventory), box = await watch(store)
        inventory.script.withLock {
            $0.steps = [(.zero, 0.1), (.milliseconds(100), 0.2), (.milliseconds(200), 0.3), (.zero, 0.35),
                        (.milliseconds(300), 1.0)]
        }
        #expect(await store.read([.de]) == [.de: .downloadable])
        #expect(store.missing(.de))
        #expect(await store.install(.de) == .installed)
        // 0.1, 0.2 and 0.35 came sooner than 250 ms after the last told state: they are not shown
        #expect(box.all == [.downloadable, .downloading(0), .downloading(0.3), .downloading(1.0), .installed])
        #expect(!store.missing(.de))
    }

    @Test func anUnreadModelCountsAsThereSoTheKeyPressNeverWaits() {
        let store = store(Inventory())
        #expect(!store.missing(.de) && store.states.isEmpty)
    }

    /// Apple returns no request when there is nothing to install: that alone is no success (the old code
    /// took it for one). The state is read again and says what is true.
    @Test func noRequestIsNotTakenForInstalled() async {
        let inventory = Inventory(), store = store(inventory)
        inventory.script.withLock { $0.asked = false }
        #expect(await store.install(.de) == .downloadable)
        #expect(store.missing(.de))
        inventory.status.withLock { $0 = .unsupported }
        #expect(await store.install(.de) == .unsupported)
    }

    @Test func aShareThatStandsForTheStallTimeWaitsForTheNetwork() async {
        let inventory = Inventory(), store = store(inventory), box = await watch(store)
        inventory.script.withLock {
            $0.steps = [(.seconds(1), 0.3), (.seconds(29), 0.3), (.seconds(1), 0.3), (.seconds(1), 0.4)]
        }
        _ = await store.install(.de)
        #expect(box.all == [.downloading(0), .downloading(0.3), .downloading(nil), .downloading(0.4), .installed])
    }

    @Test func aFailureKeepsItsReasonAndASecondClickTriesAgain() async {
        let inventory = Inventory(), store = store(inventory)
        inventory.script.withLock { $0.fails = true }
        guard case .failed = await store.install(.de) else { Issue.record("no failure"); return }
        #expect(store.missing(.de))
        #expect(await store.read([.de]) == [.de: .downloadable])  // the next look says what Apple says
        inventory.script.withLock { $0.fails = false }
        #expect(await store.install(.de) == .installed)
        #expect(inventory.installs.withLock { $0 } == 2)
    }

    @Test func aSecondClickJoinsTheRunningDownloadAndCancelEndsIt() async {
        let inventory = Inventory(), store = store(inventory)
        inventory.waits.withLock { $0 = true }
        async let first = store.install(.de)
        while inventory.gate.withLock({ $0 == nil }) { await Task.yield() }
        async let second = store.install(.de)
        for _ in 0..<50 { await Task.yield() }
        #expect(store.states[.de] == .downloading(0))
        #expect(await store.read([.de])[.de] == .downloading(0))  // a look in between does not overwrite the share
        await store.cancel(.de)
        let ends = await [first, second]
        #expect(ends == [.downloadable, .downloadable])
        #expect(inventory.installs.withLock { $0 } == 1)
    }

    /// Review K1: a look that started before a download and answers after it must not put "missing" back.
    @Test func aSlowLookNeverOverwritesWhatAnInstallFound() async {
        let inventory = Inventory(), store = store(inventory)
        inventory.holdNext.withLock { $0 = true }
        async let look = store.read([.de])
        while inventory.held.withLock({ $0 == nil }) { await Task.yield() }
        #expect(await store.install(.de) == .installed)
        inventory.release()
        _ = await look
        #expect(store.states[.de] == .installed && !store.missing(.de))
    }

    // MARK: the dictation and the cache (review W3)

    private struct Heard: DictationAnalyzer {
        func feed(_ chunk: AudioChunk) throws {}
        func finish() async throws -> Recognition { Recognition(text: "Hallo") }
        func cancel() async {}
    }
    private struct NoModel: Error {}
    /// One dictation of an empty stream; `works` says whether `prepare` finds the model.
    private func dictate(_ store: ModelStore, works: Bool) async -> DictationRun {
        var recognizer = AppleDictation(models: store)
        recognizer.prepare = { _ in if works { Heard() } else { throw NoModel() } }
        let (chunks, input) = AsyncStream.makeStream(of: AudioChunk.self)
        input.finish()
        return await recognizer.dictate(chunks)
    }
    private func settled(_ store: ModelStore, missing: Bool) async -> Bool {
        for _ in 0..<2_000 where store.missing(.de) != missing { await Task.yield() }
        return store.missing(.de) == missing
    }

    /// Before: the cache said "missing" (macOS was still loading at launch), the model arrived, and every
    /// dictation ended at once with `model_missing` until the menu was opened.
    @Test func aStaleMissingNeverBlocksADictationAndIsReadAgain() async {
        let inventory = Inventory(), store = store(inventory)
        _ = await store.read([.de])
        #expect(store.missing(.de))
        inventory.status.withLock { $0 = .installed }  // macOS finished on its own; nobody told the store
        let run = await dictate(store, works: true)
        #expect(run.recognition?.text == "Hallo" && run.failure == nil)
        #expect(await settled(store, missing: false), "the look in the background corrects the cache")
    }

    @Test func aMissingModelIsNamedOnlyWhenPrepareReallyFailed() async {
        let inventory = Inventory(), store = store(inventory)
        _ = await store.read([.de])
        let run = await dictate(store, works: false)
        #expect(run.recognition == nil && run.failure == "model_missing")
        // not read yet: the failure keeps its old name, the file run follows as before
        #expect(await dictate(self.store(Inventory()), works: false).failure == "prepare")
    }

    @Test func aModelThatWentAwayIsNoticedAfterTheFailedPrepare() async {
        let inventory = Inventory(), store = store(inventory)
        inventory.status.withLock { $0 = .installed }
        _ = await store.read([.de])
        inventory.status.withLock { $0 = .downloadable }
        #expect(await dictate(store, works: false).failure == "prepare")
        #expect(await settled(store, missing: true))
    }

    @Test func withTheModelInstalledADictationAsksTheInventoryNothing() async {
        let inventory = Inventory(), store = store(inventory)
        inventory.status.withLock { $0 = .installed }
        _ = await store.read([.de])
        let before = inventory.reads.withLock { $0 }
        for _ in 0..<5 { #expect(await dictate(store, works: true).recognition != nil) }
        for _ in 0..<200 { await Task.yield() }
        #expect(inventory.reads.withLock { $0 } == before)
    }
}
