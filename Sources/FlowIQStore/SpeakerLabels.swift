/// One stretch of one speaker from the separation on the Mac (v1.3), seconds from the recording's start.
public struct SpeakerTurn: Sendable, Equatable {
    public let speaker: Int, start: Double, end: Double
    public init(speaker: Int, start: Double, end: Double) {
        (self.speaker, self.start, self.end) = (speaker, start, end)
    }
}

/// Speakers for the lines of one track (v1.3; measured on the owner's recordings against the after-run's speakers:
/// device 33.6 % to 14.5 %, call other side 32.4 % to 15.0 % of the speech time wrongly assigned, room no gain).
enum SpeakerLabels {
    static let window = 30.0, minimum = 3.0
    /// A number from 1 for every own line, in order of first appearance; nil for the other track's lines. A line gets
    /// the speaker with the most time from its start to the next own line's start (at most 30 s; a line of the other
    /// track in between does not cut it); a speaker with under 3 s in all never wins; a line without any speaker
    /// keeps the one before it.
    static func assign(starts: [Double], mine: [Bool], turns: [SpeakerTurn]) -> [Int?] {
        let total = turns.reduce(into: [Int: Double]()) { $0[$1.speaker, default: 0] += $1.end - $1.start }
        let kept = turns.filter { total[$0.speaker, default: 0] >= minimum }
        var order: [Int: Int] = [:], last: Int?
        return starts.indices.map { i in
            guard mine[i] else { return nil }
            let next = starts.indices.first { $0 > i && mine[$0] }.map { starts[$0] } ?? starts[i] + window
            let a = starts[i], e = min(a + window, max(a + 1, next))
            var share: [Int: Double] = [:]
            for t in kept where t.end > a && t.start < e {
                share[t.speaker, default: 0] += min(t.end, e) - max(t.start, a)
            }
            guard let best = share.max(by: { ($0.value, $1.key) < ($1.value, $0.key) })?.key else { return last }
            if order[best] == nil { order[best] = order.count + 1 }
            last = order[best]
            return last
        }
    }
    /// The after-run's segments of one mixed call track (v1.3.1): a segment that starts while the owner speaks keeps
    /// the owner's name. An own line runs from its start to the next line of either track (at least 1 s, at most
    /// 30 s), so the other side's lines in between stay theirs.
    static func ownSegments(_ segments: [PostSegment], starts: [Double], mine: [Bool], owner: String) -> [PostSegment] {
        let order = starts.indices.sorted { starts[$0] < starts[$1] }
        var spans: [Range<Double>] = []
        for (k, i) in order.enumerated() where mine[i] {
            let a = starts[i], next = k + 1 < order.count ? starts[order[k + 1]] : a + window
            spans.append(a..<min(a + window, max(a + 1, next)))
        }
        return segments.map { seg in
            spans.contains { $0.contains(seg.start) } ? PostSegment(start: seg.start, speaker: owner, text: seg.text)
                : seg
        }
    }
}

extension TranscriptStore {
    /// Local speakers into a file that still holds the local version (v1.3): the lines of `name` ("Gegenseite",
    /// "Raum") get `label(n)`; an after-run version stays untouched, one speaker changes nothing. Returns the count.
    func relabel(_ url: URL, name: String, turns: [SpeakerTurn], others: Int,
                 label: @Sendable (Int) -> String) throws -> Int {
        var doc = VaultDoc(try Data(contentsOf: url))
        guard ["live-lokal", "final-lokal"].contains(doc.fields["panotti_phase"] ?? "") else { return 0 }
        var lines = doc.body.components(separatedBy: "\n")
        let rows = lines.indices.filter { lines[$0].hasPrefix("**[") }, tag = "] \(name):** "
        // The speaker part only: "**[MM:SS] Name:** ", never the same words later in the text.
        let speaker = { (line: String) in line.range(of: "] ").flatMap { line[$0.lowerBound...].hasPrefix(tag)
            ? line.range(of: tag, range: $0.lowerBound..<line.endIndex) : nil } }
        let numbers = SpeakerLabels.assign(starts: rows.map { Double(VaultDoc.seconds(of: lines[$0])) },
                                           mine: rows.map { speaker(lines[$0]) != nil }, turns: turns)
        let found = Set(numbers.compactMap { $0 }).count
        guard found > 1 else { return found }
        for (row, n) in zip(rows, numbers) {
            guard let n, let r = speaker(lines[row]) else { continue }
            lines[row].replaceSubrange(r, with: "] \(label(n)):** ")
        }
        doc.body = lines.joined(separator: "\n")
        doc.fields["sprecher_erkannt"] = String(found + others)
        doc.fields["sprecher_lokal"] = "pyannote-community-1"
        if !doc.others.contains("sprecher_lokal") { doc.others.append("sprecher_lokal") }
        try fs.replace(url, with: doc.data)
        return found
    }
}

extension Aftercare {
    /// After a stop or a device import (v1.3): the track's speakers on the Mac, one run after the other in the
    /// background; a failure only logs, the file keeps its lines. `settle()` waits for it.
    func separate(_ file: URL, audio: URL?, mode: RecordingMode) {
        guard let speakers, let audio else { return }
        let before = labeling, (name, others) = mode == .call ? ("Gegenseite", 1) : ("Raum", 0)
        labeling = Task {
            await before?.value
            let began = ContinuousClock.now, turns = await speakers(audio)
            var found = 0
            if !turns.isEmpty {
                do {
                    found = try await store.relabel(file, name: name, turns: turns, others: others) { n in
                        mode == .call ? "Gegenseite (Sprecher \(n))" : "Sprecher \(n)"
                    }
                } catch { store.log.record(LogEvent("sprecher_lokal_failed", level: .error)) }
            }
            store.log.record(LogEvent("sprecher_lokal", ["mode": .string(mode.rawValue),
                "speakers": .int(Int64(found)),
                "turns": .int(Int64(turns.count)), "ms": .double((ContinuousClock.now - began) / .milliseconds(1))]))
        }
    }
}
