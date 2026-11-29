import Testing
@testable import FlowIQStore

/// Analysis 29.11.: a mode switched off kept "Genauere Fassung wartet (n)" with a "Jetzt versuchen" that did nothing,
/// because the menu counted every queued job, also those the switch keeps from running.
struct SwitchedOffStateTests {
    @Test func aSwitchedOffModeShowsNothingWaiting() async throws {
        let rig = try AftercareReviewTests.Rig([.empty])
        defer { rig.remove() }
        _ = try await rig.room()
        await rig.aftercare.setPostEnabled(false, for: .room)
        #expect(await rig.aftercare.visibleState == .idle)
        await rig.aftercare.setPostEnabled(true, for: .room)
        #expect(await rig.aftercare.visibleState != .idle, "on again, the job shows again")
    }
}
