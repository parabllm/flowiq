/// What learning sees of one journal record (LEXIKON-KONZEPT 4, 5); `variants` nil counts for every fitting one.
public struct JournalView: Sendable, Codable, Equatable {
    public let day: Int, recognizerText: String, protectedForms: Set<String>
    public let rejectedInterventions: Int, interventionCount: Int
    public let nearMisses: [NearMiss], alternatives: [String], variants: [String]?
    public init(day: Int, recognizerText: String, protectedForms: Set<String>, rejectedInterventions: Int,
                interventionCount: Int, nearMisses: [NearMiss] = [], alternatives: [String] = [],
                variants: [String]? = nil) {
        let lowered = Set(protectedForms.map { $0.lowercased() })
        (self.day, self.recognizerText, self.protectedForms) = (day, recognizerText, lowered)
        (self.rejectedInterventions, self.interventionCount) = (rejectedInterventions, interventionCount)
        (self.nearMisses, self.alternatives, self.variants) = (nearMisses, alternatives, variants)
    }
}

public struct Candidate: Sendable, Codable, Equatable {
    public enum Source: String, Sendable, Codable { case recurringNonWord, familyPattern, nearMiss }
    /// Most frequent recognizer form; the spelling proposal, never from ElevenLabs (I4).
    public let form: String, source: Source, target: String?, dictations: Int, days: Int
}

/// K1 recurring non-word (3 dictations, 2 days), K2 family pattern, K3 near miss (twice in 2); never known forms.
public struct CandidateDetector: Sendable {
    public var minDictations = 3, minDays = 2, minRepeats = 2
    let known: Set<String>
    public init(lexicon: LexiconSnapshot = LexiconSnapshot(entries: [], families: [])) {
        known = Set(lexicon.entries.flatMap { e in
            e.canonical.lowercased().split(separator: " ").map(String.init) + e.hearingVariants.flatMap(\.heard)
        })
    }
    public func candidates(in history: [JournalView]) -> [Candidate] {
        var words: [String: (forms: [String: Int], dictations: Int, days: Set<Int>)] = [:]
        var hits: [String: (source: Candidate.Source, target: String, dictations: Int, days: Set<Int>)] = [:]
        for j in history {
            var seen = Set<String>()
            for p in Pieces.split(j.recognizerText) where p.hasLetter && !p.hasDigit && p.text.count > 1
                && !p.isUpperRun && !Phonetics.numberWords.contains(p.lower)
                && !j.protectedForms.contains(p.lower) && !known.contains(p.lower) {
                words[p.lower, default: ([:], 0, [])].forms[p.text, default: 0] += 1
                if seen.insert(p.lower).inserted {
                    words[p.lower]?.dictations += 1
                    words[p.lower]?.days.insert(j.day)
                }
            }
            for m in Set(j.nearMisses.map { "\($0.rule)\t\($0.before.lowercased())\t\($0.target)" }) {
                let parts = m.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
                let source: Candidate.Source = parts[0] == RuleName.family ? .familyPattern : .nearMiss
                hits[parts[1] + "\t" + parts[2], default: (source, parts[2], 0, [])].dictations += 1
                hits[parts[1] + "\t" + parts[2]]?.days.insert(j.day)
            }
        }
        let k1 = words.filter { $0.value.dictations >= minDictations && $0.value.days.count >= minDays }.map { w in
            let form = w.value.forms.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.first?.key ?? w.key
            return Candidate(form: form, source: .recurringNonWord, target: nil, dictations: w.value.dictations,
                             days: w.value.days.count)
        }
        let k23 = hits.filter { $0.value.dictations >= minRepeats }.map { h in
            Candidate(form: String(h.key.prefix { $0 != "\t" }), source: h.value.source, target: h.value.target,
                      dictations: h.value.dictations, days: h.value.days.count)
        }
        return (k1 + k23).sorted { ($0.source.rawValue, $0.form) < ($1.source.rawValue, $1.form) }
    }
}

public enum ProbationVerdict: String, Sendable, Codable {
    case promote, keepProbation, reject, retire, suspend
}

/// What a probation run says about one variant: the verdict and the days of the dictations it fits.
public struct Ruling: Sendable, Equatable {
    public let entry: String, variant: HearingVariant, verdict: ProbationVerdict, days: [Int]
}

/// One variant's evidence over the history (4.3, 4.4): all a verdict needs, so new dictations only add to it.
struct Evidence: Sendable {
    var at: [Int] = [], days: [Int] = [], hits = 0, offered = false, undoneAt: Int?, many = false, wordAt: Int?
    mutating func add(_ v: HearingVariant, _ j: JournalView, _ pieces: [Piece], at index: Int, target: String?) {
        let n = pieces.indices.filter { LexiconIndex.fits(v, pieces, $0) }.count
        guard n > 0 else { return }
        if undoneAt == nil, j.rejectedInterventions > 0, j.variants?.contains(v.id) ?? true {
            (undoneAt, many) = (index, j.interventionCount > 1)
        }
        if wordAt == nil, v.heard.contains(where: j.protectedForms.contains) { wordAt = index }
        offered = offered || target.map { t in j.alternatives.contains { Probation.spells($0, t) } } == true
        (hits, at, days) = (hits + n, at + [index], days + [j.day])
    }
    /// The first undo stills an active variant, the first protected hit rejects all but the owner's real words.
    func verdict(_ v: HearingVariant, proven: Bool) -> ProbationVerdict {
        if v.status == .retired { return .retire }
        if v.status == .suspended { return .suspend }
        let undone = v.status == .active ? undoneAt : nil
        let word = v.origin == .userClick && v.replacesProtectedWord ? nil : wordAt
        if let undone, undone <= word ?? undone { return many ? .suspend : .retire }
        if word != nil { return .reject }
        let enough = hits >= Probation.minHits && at.count >= Probation.minDictations
        return enough || hits > 0 && !v.replacesProtectedWord && (proven || offered) ? .promote : .keepProbation
    }
}

/// What probation keeps between runs: the history it has read and the evidence per variant, forms and target.
public struct ProbationMemory: Sendable {
    var history: [JournalView] = [], evidence: [String: Evidence] = [:]
    public var read = 0  // dictations the last run read: the new ones, or all for a new variant or history
    public init() {}
}

/// Pure probation (4.3, 4.4): 2 hits in 2 dictations, no protected hit, an undo stills at once; one hit suffices
/// for a proven target (N.3) or when the recognizer offered the target as alternative.
public enum Probation {
    public static let minHits = 2
    public static let minDictations = 2
    public static func evaluate(_ v: HearingVariant, over history: [JournalView], target: String? = nil,
                                proven: Bool = false) -> ProbationVerdict {
        var e = Evidence()
        for (i, j) in history.enumerated() { e.add(v, j, Pieces.split(j.recognizerText), at: i, target: target) }
        return e.verdict(v, proven: proven)
    }
    /// Every variant of the confirmed entries (A.7), verdicts as a run over all of `history`. Reads only what
    /// `memory` has not seen: new dictations, a new or changed variant once in full; another history starts over.
    public static func rulings(_ entries: [CanonEntry], over history: [JournalView],
                               memory: inout ProbationMemory) -> [Ruling] {
        if !history.starts(with: memory.history) { memory = ProbationMemory() }
        let known = memory.history.count, old = memory.evidence, confirmed = entries.filter { $0.status == .confirmed }
        let key = { (e: CanonEntry, v: HearingVariant) in "\(e.id)\t\(v.id)\t\(v.heard)\t\(v.context)\t" + e.canonical }
        let from = confirmed.allSatisfy { e in e.hearingVariants.allSatisfy { old[key(e, $0)] != nil } } ? known : 0
        let pieces = history[from...].map { Pieces.split($0.recognizerText) }
        (memory.history, memory.evidence, memory.read) = (history, [:], history.count - from)
        return confirmed.flatMap { e in
            let found = e.hearingVariants.map { v in
                var mine = old[key(e, v)] ?? Evidence()
                for i in (old[key(e, v)] == nil ? 0 : known)..<history.count {
                    mine.add(v, history[i], pieces[i - from], at: i, target: e.canonical)
                }
                memory.evidence[key(e, v)] = mine
                return (v, mine)
            }
            let pooled = found.filter { !$0.0.replacesProtectedWord && $0.0.status != .suspended
                && $0.0.status != .retired }.flatMap(\.1.at)
            let proven = CorrectionRules.proven(e) || pooled.count >= minHits && Set(pooled).count >= minDictations
            return found.map { Ruling(entry: e.id, variant: $0, verdict: $1.verdict($0, proven: proven), days: $1.days)
            }
        }
    }
    /// True when some run of up to 4 pieces of an alternative has the key of `target`.
    static func spells(_ alternative: String, _ target: String) -> Bool {
        let p = Pieces.split(alternative).map(\.lower), key = LexiconSnapshot.key(target)
        return p.indices.contains { i in (i..<min(i + 4, p.count)).contains { p[i...$0].joined() == key } }
    }
}
/// Shadow mode (22.11.): a probation variant never fires, each after-run judges it. Where the local text holds the
/// heard form (context included), the aligned after-run words write the target (`confirmed`) or the heard form
/// itself (counter evidence); another wording, or a replaced block of more than `block` words, says nothing.
public enum Shadow {
    public struct Verdict: Sendable, Equatable { public let entry, variant: String, confirmed: Bool }
    public static let minConfirmations = 3, minDays = 2, block = 6  // `due`: ready for the owner's click
    public static func due(days: [Int]) -> Bool { days.count >= minConfirmations && Set(days).count >= minDays }
    public static func judge(_ entries: [CanonEntry], local: String, postRun: String) -> [Verdict] {
        let a = PairAligner.words(local), b = PairAligner.words(postRun), ops = PairAligner.align(a, b)
        let text = a.joined(separator: " "), pieces = Pieces.split(text)
        let word = { (i: Int) in text[..<pieces[i].range.lowerBound].filter { $0 == " " }.count }
        let rules = entries.filter { $0.status == .confirmed }.flatMap { e in e.hearingVariants.map { (e, $0) } }
        return rules.filter { $0.1.status == .probation && !$0.1.heard.isEmpty }.flatMap { e, v in
            pieces.indices.filter { LexiconIndex.fits(v, pieces, $0) }.compactMap { i -> Verdict? in
                let span = word(i)..<word(i + v.heard.count - 1) + 1, there = ops.filter {
                    $0.a.overlaps(span) && ($0.kind == .equal || $0.b.count <= block)
                }.flatMap { op in  // equal blocks word by word, a short replaced block as a whole
                    op.kind == .equal ? b[op.b].dropFirst(max(span.lowerBound, op.a.lowerBound) - op.a.lowerBound)
                        .prefix(span.clamped(to: op.a).count) : b[op.b]
                }.joined(separator: " ")
                let said = Pieces.split(there).map(\.lower), hit = Probation.spells(there, e.canonical)
                return hit || said.contains(v.heard) ? Verdict(entry: e.id, variant: v.id, confirmed: hit) : nil
            }
        }
    }
}
