import Foundation
import Testing

/// Runs scripts/install.sh against throwaway folders (28.11.): a dummy bundle signed ad hoc, `pgrep` and `ps`
/// replaced by doubles on the PATH, so no real FlowIQ is looked at, started or touched.
struct InstallScriptTests {
    static let repo = LineBudgetScriptTests.repo
    let root: URL
    var bin: URL { root.appending(path: "bin") }
    var build: URL { root.appending(path: "bau") }
    var target: URL { root.appending(path: "ziel") }
    var other: URL { root.appending(path: "woanders") }

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "flowiq-install-\(UUID().uuidString)")
        let app = build.appending(path: "FlowIQ.app/Contents")
        try FileManager.default.createDirectory(at: app.appending(path: "MacOS"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try script("#!/bin/sh\nexit 0\n", at: app.appending(path: "MacOS/FlowIQ"))
        let plist = ["CFBundleIdentifier": "de.flowiq.test", "CFBundleExecutable": "FlowIQ",
                     "CFBundlePackageType": "APPL"]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: app.appending(path: "Info.plist"))
        let signed = try Self.run("/usr/bin/codesign", ["--force", "--sign", "-", app.deletingLastPathComponent().path])
        try #require(signed.status == 0, "\(signed.output)")
        try double("pgrep", "exit 1")  // nothing runs
        try double("ps", "echo /irgendwo/build/FlowIQ.app/Contents/MacOS/FlowIQ")
    }

    private func script(_ text: String, at url: URL) throws {
        try text.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }
    private func double(_ name: String, _ body: String) throws {
        try script("#!/bin/sh\n\(body)\n", at: bin.appending(path: name))
    }
    private func cleanup() {
        do { try FileManager.default.removeItem(at: root) } catch { Issue.record("cleanup failed: \(error)") }
    }
    static func run(_ tool: String, _ arguments: [String], environment: [String: String] = [:]) throws
        -> (status: Int32, output: String) {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(filePath: tool)
        process.arguments = arguments
        process.environment = ProcessInfo.processInfo.environment.merging(environment) { _, new in new }
        (process.standardOutput, process.standardError) = (pipe, pipe)
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }
    private func install(into place: String? = nil, others: String? = nil) throws -> (status: Int32, output: String) {
        try Self.run("/bin/bash", [Self.repo.appending(path: "scripts/install.sh").path, "prod"], environment: [
            "PATH": bin.path + ":/usr/bin:/bin:/usr/sbin:/sbin", "FLOWIQ_BUILD_DIR": build.path,
            "FLOWIQ_INSTALL_DIR": place ?? target.path,
            "FLOWIQ_OTHER_DIRS": others ?? "\(other.path):\(target.path)"])
    }

    /// Review K8: the paths were compared as text, so the copy just installed was reported as a second one when
    /// the folder was named with a trailing slash or through a link.
    @Test func theCopyJustInstalledIsNeverReportedAsASecondOne() throws {
        defer { cleanup() }
        var result = try install(into: target.path + "/", others: target.path)
        #expect(result.status == 0 && !result.output.contains("zweite Kopie"), "\(result.output)")
        let link = root.appending(path: "verweis")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        result = try install(into: link.path, others: "\(target.path):\(link.path)/")
        #expect(result.status == 0 && !result.output.contains("zweite Kopie"), "\(result.output)")
    }

    @Test func installsTwiceInARowAndWarnsAgainstStartingTheBuildCopy() throws {
        defer { cleanup() }
        for _ in 0..<2 {
            let result = try install()
            #expect(result.status == 0, "\(result.output)")
            #expect(result.output.contains("Nicht \(build.path)/FlowIQ.app starten, nur die installierte Kopie."))
            #expect(!result.output.contains("zweite Kopie"))
        }
        let found = try FileManager.default.contentsOfDirectory(atPath: target.path)
        #expect(found == ["FlowIQ.app"])  // one copy, nothing hidden left behind
    }

    @Test func aSecondCopyElsewhereIsReportedAndNotDeleted() throws {
        defer { cleanup() }
        let second = other.appending(path: "FlowIQ.app")
        try FileManager.default.createDirectory(at: second, withIntermediateDirectories: true)
        let result = try install()
        #expect(result.status == 0, "\(result.output)")
        #expect(result.output.contains("Achtung: zweite Kopie gefunden, bitte eine löschen: \(second.path)"))
        #expect(FileManager.default.fileExists(atPath: second.path))
    }

    /// Before: only the PID. A start from build/ and the installed copy look the same without the path.
    @Test func aRunningCopyIsNamedWithItsPathAndNothingIsInstalled() throws {
        defer { cleanup() }
        try double("pgrep", "echo 4242")
        let result = try install()
        #expect(result.status == 1)
        let said = "FlowIQ läuft noch (PID 4242, /irgendwo/build/FlowIQ.app/Contents/MacOS/FlowIQ)"
        #expect(result.output.contains(said))
        #expect(!FileManager.default.fileExists(atPath: target.appending(path: "FlowIQ.app").path))
    }

    @Test func whatAnAbortedInstallLeftIsRemovedAndSaid() throws {
        defer { cleanup() }
        let rest = target.appending(path: ".FlowIQ.app.neu")
        try FileManager.default.createDirectory(at: rest, withIntermediateDirectories: true)
        let result = try install()
        #expect(result.status == 0, "\(result.output)")
        #expect(result.output.contains("Rest eines abgebrochenen Installierens entfernt: \(rest.path)"))
        #expect(!FileManager.default.fileExists(atPath: rest.path))
    }
}
