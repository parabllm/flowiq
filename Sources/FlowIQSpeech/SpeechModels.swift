import Speech

/// One language's speech model as Einrichten, the menu and the dictation see it (28.11.).
/// `downloading(nil)`: the share stood still for the stall time, Apple waits for the network.
public enum ModelState: Sendable, Equatable {
    case installed, downloadable, downloading(Double?), unsupported, failed(String)
}

/// The seam to Apple's asset inventory. `install` reports its share every `every`; false means Apple had nothing
/// to install, and the caller reads the state again instead of taking that for success.
public protocol ModelInventory: Sendable {
    func state(_ language: RecordingLanguage) async -> ModelState
    func install(_ language: RecordingLanguage, every: Duration,
                 progress: @escaping @Sendable (Double) async -> Void) async throws -> Bool
}

public struct AppleInventory: ModelInventory {
    public init() {}
    public func state(_ language: RecordingLanguage) async -> ModelState {
        switch await AssetInventory.status(forModules: [FileTranscriber.module(.init(identifier: language.rawValue))]) {
        case .installed: .installed
        case .unsupported: .unsupported
        default: .downloadable  // also `downloading` without a request of ours: a click joins it and shows the share
        }
    }
    public func install(_ language: RecordingLanguage, every: Duration,
                        progress: @escaping @Sendable (Double) async -> Void) async throws -> Bool {
        let module = FileTranscriber.module(Locale(identifier: language.rawValue))
        guard let job = try await AssetInventory.assetInstallationRequest(supporting: [module]) else { return false }
        let share = job.progress
        let ticker = Task {
            while !Task.isCancelled {
                await progress(share.fractionCompleted)
                try await Task.sleep(for: every)
            }
        }
        defer { ticker.cancel() }
        try await withTaskCancellationHandler { try await job.downloadAndInstall() } onCancel: { share.cancel() }
        return true
    }
}

/// The models' states (28.11.): read at launch, after an install, when the app comes to the front or the Mac wakes,
/// and after a dictation that failed to prepare. The Fn path asks `missing` from the cache and never waits for Apple.
public actor ModelStore {
    public typealias Instant = ContinuousClock.Instant
    private let inventory: any ModelInventory, log: EventLog?, every: Duration, stall: Duration
    private let now: @Sendable () -> Instant, cache = Mutex<[RecordingLanguage: ModelState]>([:])
    private var jobs: [RecordingLanguage: Task<ModelState, Never>] = [:], onChange: @Sendable () -> Void = {}
    private var marks: [RecordingLanguage: (share: Double, moved: Instant, told: Instant)] = [:]
    private var installs: [RecordingLanguage: Int] = [:]  // a look that an install overtook is dropped (review K1)
    public init(inventory: any ModelInventory = AppleInventory(), log: EventLog? = nil, every: Duration,
                stall: Duration, now: @escaping @Sendable () -> Instant = { .now }) {
        (self.inventory, self.log, self.every, self.stall, self.now) = (inventory, log, every, stall, now)
    }
    public func observe(_ onChange: @escaping @Sendable () -> Void) { self.onChange = onChange }
    public nonisolated var states: [RecordingLanguage: ModelState] { cache.withLock { $0 } }
    /// True only once a read found the model not installed; unread counts as there (the recognizer finds out).
    public nonisolated func missing(_ l: RecordingLanguage) -> Bool { states[l] ?? .installed != .installed }
    @discardableResult public func read(_ languages: [RecordingLanguage]) async -> [RecordingLanguage: ModelState] {
        for l in languages where jobs[l] == nil {
            let before = installs[l], state = await inventory.state(l)
            guard jobs[l] == nil, installs[l] == before, states[l] != state else { continue }
            log?.record(LogEvent("model_state", ["language": .string(l.rawValue), "state": .string("\(state)")]))
            set(l, state)
        }
        return states
    }
    /// "Laden": one download per language, a second click joins the running one.
    @discardableResult public func install(_ l: RecordingLanguage) async -> ModelState {
        if let job = jobs[l] { return await job.value }
        let start = now()
        (marks[l], installs[l]) = ((0, start, start), (installs[l] ?? 0) + 1)
        set(l, .downloading(0))
        let job = Task { await self.run(l, since: start) }
        jobs[l] = job
        return await job.value
    }
    public func cancel(_ l: RecordingLanguage) { jobs[l]?.cancel() }
    private func run(_ l: RecordingLanguage, since start: Instant) async -> ModelState {
        var result = "done", end: ModelState
        do {
            let asked = try await inventory.install(l, every: every) { [weak self] in await self?.progress(l, $0) }
            (end, result) = (await inventory.state(l), asked ? "done" : "nothing_to_install")
        } catch {
            if Task.isCancelled { (end, result) = (await inventory.state(l), "cancelled") } else {
                (end, result) = (.failed(error.localizedDescription), "failed")
            }
        }
        (jobs[l], marks[l]) = (nil, nil)
        set(l, end)
        log?.record(LogEvent("model_install", level: result == "failed" ? .error : .info, [
            "language": .string(l.rawValue), "ms": .double((now() - start).inSeconds * 1_000),
            "result": .string(result), "installed": .bool(end == .installed)]))
        return end
    }
    /// At most one change per `every`; a share that stands for `stall` turns into "waits for the network" at once.
    private func progress(_ l: RecordingLanguage, _ share: Double) {
        guard jobs[l] != nil, var m = marks[l] else { return }
        let at = now()
        if share != m.share { (m.share, m.moved) = (share, at) }
        let state = ModelState.downloading(at - m.moved >= stall ? nil : m.share)
        if at - m.told >= every || state == .downloading(nil) { m.told = at; set(l, state) }
        marks[l] = m
    }
    private func set(_ l: RecordingLanguage, _ state: ModelState) {
        if cache.withLock({ $0.updateValue(state, forKey: l) }) != state { onChange() }
    }
}
