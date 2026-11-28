// Hang of 23.11. (FlowIQ took no dictation until a restart): a short tap arms a stop for 0.36 s later. When the
// next Fn press came after that moment but before the timer fired (a busy Mac), one step gave the late stop and
// the new start together and stamped both with the new session. The coordinator then dropped the stop as foreign
// and the start as busy, for good. Each action must carry the session it belongs to.
import FlowIQCore
import FlowIQLog
import Foundation
import Synchronization
import Testing
@testable import FlowIQInput

private final class HandSource: KeyEventSource, Sendable {
    let handler = Mutex<Box?>(nil)
    struct Box: Sendable { let call: @Sendable (KeyEvent) -> Void }
    func start(_ handler: @escaping @Sendable (KeyEvent) -> Void) throws {
        self.handler.withLock { $0 = Box(call: handler) }
    }
    func stop() {}
    func press(_ down: Bool, at: UInt64) { handler.withLock { $0 }?.call(KeyEvent(.trigger, down: down, at: at)) }
}

private struct NoPill: PillSink { func set(_ state: PillState) {} }

struct LateTapStopTests {
    @Test func aLateTapStopKeepsItsOwnSessionWhenTheNextPressStartsANewOne() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "flowiq-latetap-\(UUID().uuidString)")
        defer {
            if FileManager.default.fileExists(atPath: root.path) {
                do { try FileManager.default.removeItem(at: root) } catch { Issue.record("cleanup: \(error)") }
            }
        }
        let source = HandSource()
        let input = InputService(source: source, profile: .development, clock: ContinuousClock(), pill: NoPill(),
                                 log: EventLog(directory: root, fs: SafeFS(confinedTo: root)))
        try input.start()
        let ms: UInt64 = 1_000_000, t0: UInt64 = 5_000 * ms
        source.press(true, at: t0)  // start, session 1
        source.press(false, at: t0 + 100 * ms)  // a tap: the stop is due at t0 + 360 ms
        source.press(true, at: t0 + 400 * ms)  // after that moment, before the timer had a chance to fire
        input.stop()
        var seen: [(InputAction, UInt64)] = []
        for await envelope in input.stream {
            seen.append((envelope.action, envelope.session))
            if seen.count == 3 { break }
        }
        #expect(seen.map(\.0) == [.start, .stop, .start])
        #expect(seen.map(\.1) == [1, 1, 2], "the stop ends session 1, the new start is session 2")
    }
}
