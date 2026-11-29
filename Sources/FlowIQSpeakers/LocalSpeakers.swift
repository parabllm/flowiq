import AVFoundation
import CoreML
import FluidAudio

/// One stretch of one speaker, seconds from the start of the file; speakers count from 0 in order of appearance.
public struct LocalTurn: Sendable, Equatable {
    public let speaker: Int, start: Double, end: Double
    public init(speaker: Int, start: Double, end: Double) {
        (self.speaker, self.start, self.end) = (speaker, start, end)
    }
}

public enum LocalSpeakersError: Error, Sendable, Equatable {
    case modelsMissing(String), tooLong(seconds: Double), unreadable(String), failed(String)
}

/// Speakers on the Mac after the stop (v1.3): FluidAudio's offline diarizer (vendored without any network code,
/// Vendor/FluidAudio) with pyannote community-1 as CoreML, loaded read-only from the app bundle, nothing written.
/// Model loading follows Talkie's TalkieDiarization (MIT, Vendor/FluidAudio/TALKIE-LICENSE).
public actor LocalSpeakers {
    /// The Hugging Face revision FluidAudio 0.18.3 was validated with; scripts/sprechermodell.sh pins the same.
    public static let revision = "df2625ac79a7ac6b65ad868fee6d80f320da4232"
    /// Longer audio is skipped: its 16-bit samples alone would take more than 460 MB.
    public static let longest = 4 * 3600.0
    static let names = ["Segmentation", "FBank", "Embedding", "PldaRho"], plda = "plda-parameters.json"
    private let folder: URL
    private var models: OfflineDiarizerModels?
    /// `folder` holds the model files directly (`<bundle>/Contents/Resources/Sprecher`).
    public init(folder: URL) { self.folder = folder }

    /// Cheap check without loading: every model, the PLDA file and the revision marker are there.
    public nonisolated static func available(in folder: URL) -> Bool {
        let fm = FileManager.default
        let there = { (path: String) in fm.fileExists(atPath: folder.appending(path: path).path) }
        guard names.allSatisfy({ there("\($0).mlmodelc/coremldata.bin") }), there(plda),
              let marker = fm.contents(atPath: folder.appending(path: ".fluidaudio-revision").path) else {
            return false
        }
        return String(decoding: marker, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) == revision
    }

    /// The speaker turns of one audio file (any format AVFoundation reads), not overlapping, sorted by start.
    public func turns(of audio: URL) async throws -> [LocalTurn] {
        let samples = try Self.samples(audio)
        guard !samples.isEmpty else { return [] }
        let models = try loaded()
        var config = OfflineDiarizerConfig()
        config.postProcessing.exclusiveSegments = true  // one speaker per instant, what the lines need
        let manager = OfflineDiarizerManager(config: config)
        manager.initialize(models: models)
        let result: DiarizationResult
        do { result = try await manager.process(audioSource: PCM16Source(samples: samples), audioLoadingSeconds: 0) }
        catch { throw LocalSpeakersError.failed(String(describing: error)) }
        return Self.turns(result.segments.map {
            ($0.speakerId, Double($0.startTimeSeconds), Double($0.endTimeSeconds))
        })
    }

    /// FluidAudio's speaker ids renumbered 0… by first appearance, empty stretches dropped.
    static func turns(_ segments: [(id: String, start: Double, end: Double)]) -> [LocalTurn] {
        var index: [String: Int] = [:]
        return segments.filter { $0.end > $0.start }.sorted { ($0.start, $0.end) < ($1.start, $1.end) }.map { s in
            let n = index[s.id] ?? index.count
            index[s.id] = n
            return LocalTurn(speaker: n, start: s.start, end: s.end)
        }
    }

    private func loaded() throws -> OfflineDiarizerModels {
        if let models { return models }
        guard Self.available(in: folder) else { throw LocalSpeakersError.modelsMissing(folder.path) }
        func load(_ name: String, _ units: MLComputeUnits) throws -> MLModel {
            let config = MLModelConfiguration()
            (config.computeUnits, config.allowLowPrecisionAccumulationOnGPU) = (units, true)
            do { return try MLModel(contentsOf: folder.appending(path: "\(name).mlmodelc"), configuration: config) }
            catch { throw LocalSpeakersError.modelsMissing("\(name): \(error.localizedDescription)") }
        }
        let loaded = OfflineDiarizerModels(segmentationModel: try load("Segmentation", .all),
                                           fbankModel: try load("FBank", .cpuOnly),
                                           embeddingModel: try load("Embedding", .all),
                                           pldaRhoModel: try load("PldaRho", .all),
                                           pldaPsi: try Self.psi(folder.appending(path: Self.plda)),
                                           compilationDuration: 0)
        models = loaded
        return loaded
    }

    /// FluidAudio's own decoding: `tensors.psi.data_base64` holds little-endian Float32 values.
    static func psi(_ url: URL) throws -> [Double] {
        struct File: Decodable { struct T: Decodable { let psi: P }; struct P: Decodable { let data_base64: String }
            let tensors: T }
        let base64: String
        do { base64 = try JSONDecoder().decode(File.self, from: Data(contentsOf: url)).tensors.psi.data_base64 }
        catch { throw LocalSpeakersError.modelsMissing("PLDA: \(error.localizedDescription)") }
        guard let data = Data(base64Encoded: base64, options: .ignoreUnknownCharacters),
              data.count >= MemoryLayout<Float>.size else { throw LocalSpeakersError.modelsMissing("PLDA leer") }
        var floats = [Float](repeating: 0, count: data.count / MemoryLayout<Float>.size)
        _ = floats.withUnsafeMutableBytes { data.copyBytes(to: $0) }
        return floats.map(Double.init)
    }

    /// The whole file as 16 kHz mono 16-bit samples (half the memory of Float), read piece by piece; all channels
    /// mixed, and a file that ends early throws.
    static func samples(_ url: URL) throws -> [Int16] {
        let file: AVAudioFile
        do { file = try AVAudioFile(forReading: url) } catch {
            throw LocalSpeakersError.unreadable(url.lastPathComponent)
        }
        let seconds = Double(file.length) / file.processingFormat.sampleRate
        guard seconds <= longest else { throw LocalSpeakersError.tooLong(seconds: seconds) }
        guard let target = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1,
                                         interleaved: false),
              let mono = AVAudioFormat(standardFormatWithSampleRate: file.processingFormat.sampleRate, channels: 1),
              let converter = AVAudioConverter(from: mono, to: target),
              let input = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 65_536),
              let mixed = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: 65_536),
              let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: 65_536) else {
            throw LocalSpeakersError.unreadable(url.lastPathComponent)
        }
        var out: [Int16] = [], ended = false, failure: (any Error)?
        out.reserveCapacity(Int(seconds * 16_000) + 16_000)
        while true {
            output.frameLength = 0
            var error: NSError?
            let status = converter.convert(to: output, error: &error) { _, state in
                if file.framePosition >= file.length { ended = true } else {  // the end itself is no error
                    do { try file.read(into: input, frameCount: 65_536) } catch { failure = error; ended = true }
                }
                if ended || input.frameLength == 0 { ended = true; state.pointee = .endOfStream; return nil }
                Self.mix(input, into: mixed)
                state.pointee = .haveData
                return mixed
            }
            if let error { throw LocalSpeakersError.unreadable(error.localizedDescription) }
            if let channel = output.int16ChannelData, output.frameLength > 0 {
                out.append(contentsOf: UnsafeBufferPointer(start: channel[0], count: Int(output.frameLength)))
            }
            if status == .endOfStream || status == .error || ended && output.frameLength == 0 { break }
        }
        // A read error or a short file in the middle: later lines would inherit the last speaker, so nothing at all.
        if let failure { throw LocalSpeakersError.unreadable(failure.localizedDescription) }
        guard Double(out.count) >= (seconds - 2) * 16_000 else { throw LocalSpeakersError.unreadable("gekürzt") }
        return out
    }

    /// Every channel into one, as FileSections hears it (the converter's own downmix leaves the rest out).
    static func mix(_ input: AVAudioPCMBuffer, into mono: AVAudioPCMBuffer) {
        mono.frameLength = input.frameLength
        guard let from = input.floatChannelData, let to = mono.floatChannelData?[0] else { return }
        let n = Int(input.format.channelCount)
        for i in 0..<Int(input.frameLength) { to[i] = (0..<n).reduce(0) { $0 + from[$1][i] } / Float(n) }
    }
}

/// 16-bit samples handed to FluidAudio as Float on demand.
struct PCM16Source: AudioSampleSource {
    let samples: [Int16]
    var sampleCount: Int { samples.count }
    func copySamples(into destination: UnsafeMutablePointer<Float>, offset: Int, count: Int) throws {
        let start = max(0, offset), n = min(count, samples.count - start)
        guard n > 0 else { return }
        for i in 0..<n { destination[i] = Float(samples[start + i]) / 32_768 }
    }
}
