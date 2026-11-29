import AVFoundation
import Foundation
import Testing
@testable import FlowIQSpeakers

/// v1.3: the shell around FluidAudio's offline diarizer. The models are not in the repo (scripts/sprechermodell.sh).
struct LocalSpeakersTests {
    @Test func speakersAreNumberedByFirstAppearanceAndEmptyStretchesDrop() {
        let turns = LocalSpeakers.turns([("B", 5, 9), ("A", 0, 4), ("B", 10, 10), ("A", 12, 15)])
        #expect(turns == [LocalTurn(speaker: 0, start: 0, end: 4), LocalTurn(speaker: 1, start: 5, end: 9),
                          LocalTurn(speaker: 0, start: 12, end: 15)])
    }

    @Test func aFolderWithoutModelsOrWithAnotherRevisionIsNotAvailable() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "flowiq-sprecher-\(UUID().uuidString)")
        defer { Self.remove(folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        #expect(!LocalSpeakers.available(in: folder))
        for name in LocalSpeakers.names {
            let model = folder.appending(path: "\(name).mlmodelc")
            try FileManager.default.createDirectory(at: model, withIntermediateDirectories: true)
            try Data([1]).write(to: model.appending(path: "coremldata.bin"))
        }
        try Data("{}".utf8).write(to: folder.appending(path: LocalSpeakers.plda))
        try Data("andere\n".utf8).write(to: folder.appending(path: ".fluidaudio-revision"))
        #expect(!LocalSpeakers.available(in: folder), "another revision")
        try Data((LocalSpeakers.revision + "\n").utf8).write(to: folder.appending(path: ".fluidaudio-revision"))
        #expect(LocalSpeakers.available(in: folder))
    }

    @Test func samplesAreSixteenKilohertzMonoAndHandedOverAsFloat() throws {
        let url = try Self.tone([(440, 1.0)], rate: 44_100)
        defer { Self.remove(url) }
        let samples = try LocalSpeakers.samples(url)
        #expect(abs(samples.count - 16_000) < 400)
        let source = PCM16Source(samples: [0, 16_384, -32_768])
        var out = [Float](repeating: 9, count: 4)
        try out.withUnsafeMutableBufferPointer { try source.copySamples(into: $0.baseAddress!, offset: 1, count: 4) }
        #expect(out == [0.5, -1, 9, 9], "only what exists is copied")
    }

    @Test func everyChannelIsHeardNotOnlyTheFirst() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "flowiq-stereo-\(UUID().uuidString).wav")
        defer { Self.remove(url) }
        do {  // the file is complete only once it is closed
            let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 2))
            let file = try AVAudioFile(forWriting: url, settings: format.settings)
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16_000))
            buffer.frameLength = 16_000
            let channels = try #require(buffer.floatChannelData)
            for i in 0..<16_000 { (channels[0][i], channels[1][i]) = (0, Float(0.2 * sin(Double(i) * 0.17))) }
            try file.write(from: buffer)
        }
        let loudest = try LocalSpeakers.samples(url).map { abs(Int($0)) }.max() ?? 0
        #expect(loudest > 1_000, "the left channel is silent, the voice is on the right")
    }

    @Test func theRevisionIsTheSameInTheCodeTheScriptAndTheChecksums() throws {
        let scripts = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../scripts")
        for name in ["sprechermodell.sh", "sprechermodell.sha256"] {
            let text = try String(contentsOf: scripts.appending(path: name), encoding: .utf8)
            #expect(text.contains(LocalSpeakers.revision), "\(name) pins another revision")
        }
    }

    @Test func withoutModelsTheRunThrowsAndNeverHangs() async throws {
        let url = try Self.tone([(440, 0.5)], rate: 16_000)
        defer { Self.remove(url) }
        let local = LocalSpeakers(folder: FileManager.default.temporaryDirectory.appending(path: "fehlt"))
        await #expect(throws: LocalSpeakersError.self) { try await local.turns(of: url) }
    }

    /// By hand, with the models and a real recording (never in the repo): FLOWIQ_SPRECHERMODELL=<folder>
    /// FLOWIQ_SPRECHERPROBE=<audio>. Prints numbers only.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["FLOWIQ_SPRECHERPROBE"] != nil))
    func aRealRecordingGivesSpeakerTurns() async throws {
        let env = ProcessInfo.processInfo.environment
        let local = LocalSpeakers(folder: URL(filePath: env["FLOWIQ_SPRECHERMODELL"] ?? ""))
        let began = ContinuousClock.now, probe = URL(filePath: env["FLOWIQ_SPRECHERPROBE"] ?? "")
        let turns = try await local.turns(of: probe), speakers = Set(turns.map(\.speaker)).count
        print("sprecher \(speakers) abschnitte \(turns.count) zeit \(ContinuousClock.now - began)")
        #expect(!turns.isEmpty)
    }

    static func remove(_ url: URL) {
        do { try FileManager.default.removeItem(at: url) } catch { Issue.record("cleanup failed") }
    }

    /// A generated file: per piece a frequency (0 = silence) and seconds; `voiced` adds harmonics like a voice.
    static func tone(_ pieces: [(hz: Double, seconds: Double)], rate: Double, voiced: Bool = false) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "flowiq-ton-\(UUID().uuidString).wav")
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1))
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        for piece in pieces {
            let n = AVAudioFrameCount(piece.seconds * rate)
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: n))
            buffer.frameLength = n
            let data = try #require(buffer.floatChannelData)[0]
            for i in 0..<Int(n) {
                let t = Double(i) / rate, base = sin(2 * .pi * piece.hz * t)
                let wave = voiced ? base + 0.5 * sin(4 * .pi * piece.hz * t) + 0.25 * sin(6 * .pi * piece.hz * t) : base
                data[i] = piece.hz == 0 ? 0 : Float(0.2 * wave)
            }
            try file.write(from: buffer)
        }
        return url
    }
}
