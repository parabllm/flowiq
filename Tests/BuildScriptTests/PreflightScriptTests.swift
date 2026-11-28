import Foundation
import Testing

/// scripts/vorpruefung.sh and its place in scripts/bundle.sh (28.11.): a new user gets one line of what to do
/// instead of a compiler message. The system tools are doubles on the PATH; nothing is built.
struct PreflightScriptTests {
    static let repo = LineBudgetScriptTests.repo
    let root = FileManager.default.temporaryDirectory.appending(path: "flowiq-vorpruefung-\(UUID().uuidString)")
    var bin: URL { root.appending(path: "bin") }

    private func cleanup() {
        do { try FileManager.default.removeItem(at: root) } catch { Issue.record("cleanup failed: \(error)") }
    }
    /// A Mac as the doubles describe it; `swift` also notes every call next to itself.
    private func mac(macos: String = "26.7.1", developer: String = "/Applications/Xcode.app/Contents/Developer",
                     swift: String = "Apple Swift version 6.4.2 (swiftlang-6.4.2)", xcode: String = "27.2") throws {
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let tools = ["sw_vers": "echo \(macos)", "xcode-select": developer.isEmpty ? "exit 2" : "echo \(developer)",
                     "swift": "echo called >> \"$(dirname \"$0\")/swift-calls\"; echo '\(swift)'",
                     "xcodebuild": "echo 'Xcode \(xcode)'; echo 'Build version 1'"]
        for (name, body) in tools {
            let url = bin.appending(path: name)
            try "#!/bin/sh\n\(body)\n".write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        }
    }
    private func run(_ script: URL, _ arguments: [String] = []) throws -> (status: Int32, output: String) {
        try InstallScriptTests.run("/bin/bash", [script.path] + arguments,
                                   environment: ["PATH": bin.path + ":/usr/bin:/bin:/usr/sbin:/sbin"])
    }
    private var preflight: URL { Self.repo.appending(path: "scripts/vorpruefung.sh") }

    @Test func versionsCompareByNumberNotByText() throws {
        defer { cleanup() }
        try mac()
        for (have, want, ok) in [("6.1", "6.2", false), ("6.2", "6.2", true), ("6.4.2", "6.2", true),
                                 ("6.10", "6.2", true), ("26", "26.0", true), ("15.7.2", "26", false)] {
            #expect((try run(preflight, ["--vergleich", have, want]).status == 0) == ok, "\(have) gegen \(want)")
        }
    }

    @Test func aFittingMacPassesQuietly() throws {
        defer { cleanup() }
        try mac()
        let result = try run(preflight)
        #expect(result.status == 0 && result.output.isEmpty, "\(result.output)")
    }

    @Test func eachGapIsNamedWithItsWayOut() throws {
        defer { cleanup() }
        try mac(swift: "Apple Swift version 6.1 (swiftlang-6.1)")
        var result = try run(preflight)
        #expect(result.status == 1 && result.output.contains("Swift 6.1, FlowIQ braucht Swift 6.2 oder neuer"))
        try mac(macos: "15.7")
        result = try run(preflight)
        #expect(result.status == 1 && result.output.contains("macOS 15.7, FlowIQ braucht macOS 26 oder neuer"))
        try mac(developer: "/Library/Developer/CommandLineTools")
        result = try run(preflight)
        #expect(result.status == 1 && result.output.contains("sudo xcode-select -s /Applications/Xcode.app"))
        try mac(developer: "")
        #expect(try run(preflight).output.contains("kein Xcode gewählt"))
        try mac(swift: "You have not agreed to the Xcode license agreements.")
        result = try run(preflight)
        #expect(result.status == 1 && result.output.contains("sudo xcodebuild -license accept"))
    }

    @Test func anOlderXcodeIsOnlyAHint() throws {
        defer { cleanup() }
        try mac(swift: "Apple Swift version 6.2 (swiftlang-6.2)", xcode: "26.4")
        let result = try run(preflight)
        #expect(result.status == 0 && result.output.contains("Xcode 26.4 ist eine ungeprüfte Fassung"))
    }

    /// A ZIP download has no `.git`: before, the build ran for minutes and died at `git rev-parse`.
    @Test func withoutGitTheBundleScriptStopsBeforeAnythingIsBuilt() throws {
        defer { cleanup() }
        try mac()
        let scripts = root.appending(path: "kopie/scripts")
        try FileManager.default.createDirectory(at: scripts, withIntermediateDirectories: true)
        for name in ["bundle.sh", "vorpruefung.sh"] {
            try FileManager.default.copyItem(at: Self.repo.appending(path: "scripts/\(name)"),
                                             to: scripts.appending(path: name))
        }
        let result = try run(scripts.appending(path: "bundle.sh"), ["prod"])
        #expect(result.status == 1)
        #expect(result.output.contains("kein Git-Klon") && result.output.contains("github.com/parabllm/flowiq"))
        #expect(!FileManager.default.fileExists(atPath: bin.appending(path: "swift-calls").path))
        #expect(!FileManager.default.fileExists(atPath: root.appending(path: "kopie/build").path))
    }
}
