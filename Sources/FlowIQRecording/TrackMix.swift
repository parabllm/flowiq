import AVFoundation

/// A call's two tracks as one mono file for the after-run (v1.3.1): microphone and other side mixed, sent once,
/// counted once. Read and written piece by piece (a 3 h call stays a few MB in memory); tracks with different rates
/// or any failure return nil, and the after-run then keeps its two tracks as before.
public enum TrackMix {
    static let piece: AVAudioFrameCount = 65_536
    /// Mixes `files` (mono or stereo, same rate) into one mono `.m4a` in `folder`; nil on any failure.
    public static func mono(_ files: [URL], folder: URL, fs: SafeFS, name: String = "gemischt") -> URL? {
        var inputs: [AVAudioFile] = []
        for file in files {
            do { inputs.append(try AVAudioFile(forReading: file)) } catch { return nil }
        }
        guard let rate = inputs.first?.processingFormat.sampleRate, rate > 0,
              inputs.allSatisfy({ $0.processingFormat.sampleRate == rate }) else { return nil }
        let out = folder.appending(path: "\(name).m4a")
        do {
            try fs.makeFolder(folder)
            try fs.createNew(out) { url in
                let writer = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC,
                                                                         AVSampleRateKey: rate,
                                                                         AVNumberOfChannelsKey: 1])
                try mix(inputs, into: writer)
            }
        } catch { return nil }
        return out
    }

    /// One piece of every track at a time, averaged over the channels, summed with a headroom gain.
    private static func mix(_ inputs: [AVAudioFile], into writer: AVAudioFile) throws {
        let buffers = inputs.compactMap { AVAudioPCMBuffer(pcmFormat: $0.processingFormat, frameCapacity: piece) }
        guard buffers.count == inputs.count,
              let mixed = AVAudioPCMBuffer(pcmFormat: writer.processingFormat, frameCapacity: piece),
              let target = mixed.floatChannelData?[0] else { throw PostFailure.empty }
        let gain = 1 / Float(inputs.count)
        while true {
            var longest = 0
            for i in 0..<Int(piece) { target[i] = 0 }
            for (file, buffer) in zip(inputs, buffers) {
                buffer.frameLength = 0
                if file.framePosition < file.length { try file.read(into: buffer, frameCount: piece) }
                guard let source = buffer.floatChannelData else { continue }
                let channels = Int(buffer.format.channelCount), n = Int(buffer.frameLength)
                for f in 0..<n {
                    var sum: Float = 0
                    for c in 0..<channels { sum += source[c][f] }
                    target[f] += sum / Float(channels) * gain
                }
                longest = max(longest, n)
            }
            guard longest > 0 else { return }
            mixed.frameLength = AVAudioFrameCount(longest)
            try writer.write(from: mixed)
        }
    }
}
