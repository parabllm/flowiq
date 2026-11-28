// R-117 in the app: with the setting on the coordinator leaves the finished dictation on the clipboard in every case,
// also when no text field takes it; off, the inserter's give-back stands. Real coordinator, artificial ports.
import FlowIQAudio
import FlowIQCore
import FlowIQInput
import FlowIQInsert
import FlowIQSpeech
import FlowIQStore
import FlowIQText
import Foundation
import Synchronization
import Testing
@testable import FlowIQ

private final class Board: PasteboardPort, KeyPosting, FocusProbing, FrontAppProbing, Sendable {
    let state = Mutex<(text: String, count: Int)>(("alt", 1))
    let focus: FocusState
    init(focus: FocusState) { self.focus = focus }
    var text: String { state.withLock { $0.text } }
    var changeCount: Int { state.withLock { $0.count } }
    func snapshot() throws -> PasteboardSnapshot { PasteboardSnapshot(items: [["t": Data(text.utf8)]]) }
    func writePromise(_ text: String, onFetch: @escaping @Sendable () -> Void) throws -> Int { try writePlain(text) }
    func writePlain(_ text: String) throws -> Int { state.withLock { $0 = (text, $0.count + 1); return $0.count } }
    func restore(_ snapshot: PasteboardSnapshot) throws {
        let old = String(decoding: snapshot.items.first?["t"] ?? Data(), as: UTF8.self)
        state.withLock { $0 = (old, $0.count + 1) }
    }
    func paste() throws {}
    func undo() throws {}
    func probe() async -> FocusState { focus }
    func frontmost() -> String? { "pid-1" }
    func frontmostName() -> String? { "Notizen" }
    var secureInputActive: Bool { false }
}

private final class Tone: CaptureSource, Sendable {
    let kind = SourceKind.microphone(InputDevice(uid: "test", isBuiltIn: true))
    let task = Mutex<Task<Void, Never>?>(nil)
    func start(deliver: @escaping @Sendable (AudioChunk) -> Void,
        onEnd: @escaping @Sendable (CaptureEnd) -> Void) async throws {
        task.withLock { $0 = Task {
            var t: UInt64 = 0
            while !Task.isCancelled {
                deliver(AudioChunk(hostTime: t, sampleRate: AudioChunk.channelRate, samples: [Float](repeating: 0.1,
                    count: 480)))
                t += 10_000_000
                do { try await Task.sleep(for: .milliseconds(10)) } catch { return }
            }
        } }
    }
    func stop() async { task.withLock { $0?.cancel() } }
}

private struct Words: DictationRecognizer {
    var text = "Hallo Welt"
    func dictate(_ chunks: AsyncStream<AudioChunk>) async -> DictationRun {
        for await _ in chunks {}
        return DictationRun(recognition: Recognition(text: text), failure: nil)
    }
}

/// The model is known to be missing (28.11.): counts the file runs that must not happen.
private final class NoModel: DictationRecognizer, Sendable {
    let fileRuns = Mutex(0)
    func dictate(_ chunks: AsyncStream<AudioChunk>) async -> DictationRun {
        for await _ in chunks {}
        return DictationRun(recognition: nil, failure: "model_missing")
    }
    func recognizeFile(_ url: URL) async -> DictationRun {
        fileRuns.withLock { $0 += 1 }
        return DictationRun(recognition: nil, failure: "file_run")
    }
}

/// What reaches the after-run and a running recording's live file.
private final class Jobs: DictationObserver, Sendable {
    let seen = Mutex<[DictationJob]>([])
    func window(started: Bool, host: UInt64) async {}
    func inserted(_ job: DictationJob) async { seen.withLock { $0.append(job) } }
}

private struct Same: TextProcessing {
    func process(_ r: Recognition) async -> ProcessedText { ProcessedText(text: r.text, interventions: []) }
}

private final class Keys: KeyEventSource, Sendable {
    let handler = Mutex<(@Sendable (KeyEvent) -> Void)?>(nil)
    func start(_ handler: @escaping @Sendable (KeyEvent) -> Void) throws { self.handler.withLock { $0 = handler } }
    func stop() {}
    func send(_ down: Bool) {
        handler.withLock { $0 }?(KeyEvent(.trigger, down: down, at: MachTime.nanos(ticks: MachTime.now())))
    }
}

private final class NoPill: PillSink, Sendable {
    let states = Mutex<[PillState]>([])
    func set(_ state: PillState) { states.withLock { $0.append(state) } }
}

@Suite(.serialized) struct KeepOnClipboardTests {
    private func dictate(focus: FocusState, keep: Bool) async throws -> String {
        try await run(focus: focus, keep: keep).text
    }
    /// The clipboard afterwards and the target app the journal names for the dictation.
    private func run(focus: FocusState, keep: Bool, recognizer: any DictationRecognizer = Words(),
                     jobs: Jobs? = nil) async throws
        -> (text: String, app: String?, failure: String?, pill: PillState?) {
        let root = FileManager.default.temporaryDirectory.appending(path: "flowiq-keep-\(UUID().uuidString)")
        defer { do { try FileManager.default.removeItem(at: root) } catch { Issue.record(error) } }
        let paths = Paths(profile: .development, applicationSupport: root), fs = SafeFS(paths: paths)
        try paths.prepare(using: fs)
        let log = EventLog(directory: paths.log, fs: fs), board = Board(focus: focus), clock = ContinuousClock()
        let keys = Keys(), pill = NoPill()
        let input = InputService(source: keys, profile: .development, clock: clock, pill: pill, log: log)
        let conductor = AudioConductor(microphone: { _ in Tone() }, desktop: { Tone() },
                                       devices: DeviceSetup(standard: InputDevice(uid: "test", isBuiltIn: true),
                                                            fallback: nil), log: log)
        let inserter = Inserter(focus: board, pasteboard: board, keys: board, front: board, clock: clock, log: log)
        let journal = DictationJournal(paths: paths, fs: fs, log: log)
        let coordinator = FlowCoordinator(paths: paths, fs: fs, conductor: conductor, recognizer: recognizer,
                                          text: Same(), inserter: inserter, journal: journal,
                                          busy: BusyState(paths: paths, fs: fs), input: input, pill: pill, log: log,
                                          clock: clock)
        await coordinator.keep(on: { keep }, pasteboard: board)
        if let jobs { await coordinator.observe(jobs) }
        try input.start()
        let pump = Task { for await e in input.stream { await coordinator.handle(e) } }
        defer { pump.cancel() }
        keys.send(true)
        try await Task.sleep(for: .milliseconds(400))
        keys.send(false)
        for _ in 0..<100 where !(await coordinator.isIdle) { try await Task.sleep(for: .milliseconds(50)) }
        try await Task.sleep(for: .milliseconds(100))
        let failed = await journal.lastFailure()
        return (board.text, await journal.history(limit: 1).first?.app,
                failed.map { $0.audio == nil ? "no_audio" : "audio_kept" }, pill.states.withLock { $0.last })
    }

    @Test func noTextFieldSettingOnLeavesTheDictation() async throws {
        #expect(try await dictate(focus: .notTextField, keep: true) == "Hallo Welt")
    }

    @Test func noTextFieldSettingOffKeepsTheOldClipboard() async throws {
        #expect(try await dictate(focus: .notTextField, keep: false) == "alt")
    }

    @Test func landedSettingOnLeavesTheDictationAfterTheGiveBack() async throws {
        #expect(try await dictate(focus: .textField(preceding: nil), keep: true).hasSuffix("Hallo Welt"))
    }

    /// 28.11.: a dictation without the speech model fails as such, the audio is kept, and the file run over the
    /// same missing model is not tried (before: `prepare`, then a file run that failed again).
    @Test func aMissingModelFailsWithoutAFileRunAndKeepsTheAudio() async throws {
        let recognizer = NoModel()
        let out = try await run(focus: .textField(preceding: nil), keep: true, recognizer: recognizer)
        #expect(out.text == "alt" && out.failure == "audio_kept")
        #expect(recognizer.fileRuns.withLock { $0 } == 0)
    }

    /// 28.11.: a German dictation recognized as nothing but "you" is not inserted and not put on the clipboard
    /// (before: "you" landed in the field). Review W1: it must not vanish either. It is a failed dictation with
    /// its audio kept, so the menu says "Diktat nicht erkannt" with "Erneut erkennen"; the after-run gets it too.
    @Test(arguments: ["you", "You."])
    func aPhantomDictationFailsVisiblyKeepsItsAudioAndGoesToTheAfterRun(text: String) async throws {
        let jobs = Jobs()
        let out = try await run(focus: .textField(preceding: nil), keep: true, recognizer: Words(text: text),
                                jobs: jobs)
        #expect(out.text == "alt" && out.failure == "audio_kept" && out.pill == .failed)
        let job = try #require(jobs.seen.withLock { $0 }.first)
        #expect(job.insertedText.isEmpty && job.language == "de" && job.audio.isFileURL)
    }

    @Test func aDictationWithOtherWordsNextToYouIsInsertedAsBefore() async throws {
        let out = try await run(focus: .textField(preceding: nil), keep: true, recognizer: Words(text: "you know"))
        #expect(out.text.hasSuffix("you know"))
    }

    /// 16.11.: the journal names the target app (its name, not "pid-1"), also when no text field took it.
    @Test func journalNamesTheTargetApp() async throws {
        #expect(try await run(focus: .textField(preceding: nil), keep: false).app == "Notizen")
        #expect(try await run(focus: .notTextField, keep: false).app == "Notizen")
    }
}
