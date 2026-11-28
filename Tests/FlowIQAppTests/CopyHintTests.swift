// Two copies of the app (28.11.): the build output is told apart from the installed copy, never registers for
// login and says so; a second copy that gave way is named once with both places. Invented paths only.
import Foundation
import Testing
@testable import FlowIQ

@MainActor @Suite struct CopyHintTests {
    private func entry(_ alert: AppAlert) -> MenuEntry {
        var s = MenuState(profile: .production, settings: .defaults(for: .production))
        s.alerts = [alert]
        return StatusMenuModel.entries(s)[0]
    }

    @Test func theBuildOutputAndAnAbortedInstallAreNoInstalledCopy() {
        let package = { (path: String) in path == "/repos/flowiq/Package.swift" }
        #expect(Runtime.isBuildCopy(URL(filePath: "/repos/flowiq/build/FlowIQ.app"), exists: package))
        #expect(!Runtime.isBuildCopy(URL(filePath: "/home/Applications/FlowIQ.app"), exists: package))
        #expect(Runtime.isBuildCopy(URL(filePath: "/home/Applications/.FlowIQ.app.neu"), exists: package))
        // a folder that is only called build, without a package next to it, is someone's own choice
        #expect(!Runtime.isBuildCopy(URL(filePath: "/home/build/FlowIQ.app"), exists: package))
    }

    /// Review W4 (measured 28.11.): trial builds in `local/build-*` below the package were no build copy and
    /// would have registered for login. Any folder above the bundle with a `Package.swift` makes it one; the two
    /// install folders never do, whatever lies around them.
    @Test func trialBuildsBelowThePackageAreBuildCopiesAndInstallFoldersNeverAre() {
        let package = { (path: String) in path == "/repos/flowiq/Package.swift" }
        let home = URL(filePath: "/home")
        for path in ["/repos/flowiq/local/build-lexikon/FlowIQ.app", "/repos/flowiq/local/a/b/FlowIQ Dev.app"] {
            #expect(Runtime.isBuildCopy(URL(filePath: path), exists: package, home: home), "\(path)")
        }
        let everywhere = { (_: String) in true }  // even a package in the home folder or at the root
        #expect(!Runtime.isBuildCopy(URL(filePath: "/home/Applications/FlowIQ.app"), exists: everywhere, home: home))
        #expect(!Runtime.isBuildCopy(URL(filePath: "/Applications/FlowIQ.app"), exists: everywhere, home: home))
        #expect(Runtime.isBuildCopy(URL(filePath: "/home/Applications/.FlowIQ.app.neu"), exists: package, home: home))
        #expect(!Runtime.isBuildCopy(URL(filePath: "/home/Schreibtisch/FlowIQ.app"), exists: package, home: home))
    }

    /// Review K3: the hint about a second copy goes with the Finder click, the build-folder warning comes back.
    @Test func afterTheFinderClickABuildCopyStillSaysSo() {
        let both = AppAlert.copy(running: "/repos/flowiq/build/FlowIQ.app", other: "/home/Applications/FlowIQ.app")
        #expect(AppModel.afterReveal(both, buildCopy: true) == .copy(running: "/repos/flowiq/build/FlowIQ.app",
                                                                     other: nil))
        #expect(AppModel.afterReveal(both, buildCopy: false) == nil)
        let build = AppAlert.copy(running: "/repos/flowiq/build/FlowIQ.app", other: nil)
        #expect(AppModel.afterReveal(build, buildCopy: true) == build)
        #expect(AppModel.afterReveal(nil, buildCopy: false) == nil)
    }

    @Test func onlyOtherCopiesThatStillExistAreListed() {
        let own = URL(filePath: "/home/Applications/FlowIQ.app")
        let found = [own, URL(filePath: "/Applications/FlowIQ.app"), URL(filePath: "/weg/FlowIQ.app"),
                     URL(filePath: "/home/Applications/FlowIQ.app/")]
        let copies = Runtime.otherCopies(found, own: own) { $0 != "/weg/FlowIQ.app" }
        #expect(copies.map(\.path) == ["/Applications/FlowIQ.app"])
    }

    @Test func aCopyFromTheBuildFolderSaysSoWithTheFinderStep() {
        var ui = AppModel.Shown()
        (ui.tapRunning, ui.copy) = (true, .copy(running: "/repos/flowiq/build/FlowIQ.app", other: nil))
        let list = AppModel.alerts(ui, silent: false, limit: 0)
        #expect(list == [.copy(running: "/repos/flowiq/build/FlowIQ.app", other: nil)])
        let row = entry(list[0])
        #expect(row.title == "Läuft aus dem Bau-Ordner, nicht installiert" && row.detail == "Im Finder zeigen")
        #expect(row.action == .reveal(URL(filePath: "/repos/flowiq/build/FlowIQ.app")))
    }

    @Test func aSecondCopyThatGaveWayIsNamedWithBothPlaces() {
        let row = entry(.copy(running: "/home/Applications/FlowIQ.app", other: "/repos/flowiq/build/FlowIQ.app"))
        #expect(row.title == "FlowIQ läuft schon aus /home/Applications/FlowIQ.app.\n"
            + "Die Kopie unter /repos/flowiq/build/FlowIQ.app wurde nicht gestartet.")
        #expect(row.action == .reveal(URL(filePath: "/repos/flowiq/build/FlowIQ.app")))
    }
}
