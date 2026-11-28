import AppKit

/// `lexikon-import --lexikon <…/FlowIQ/lexikon/lexikon.json> --datei <json> [--trocken]` (22.11.): the owner's words
/// as clicks on a scratch copy that then replaces the file once; its probation run tells what the next start stills.
enum LexiconImport {
    struct Row: Decodable { let canonical: String, kind: EntryKind?, heard, context: [String]?, status: VariantStatus? }
    struct Batch: Decodable { let entries, variants: [Row] }
    static func run(_ args: Args, appRuns: Bool? = nil) async throws -> [String] {
        let file = try args.url("lexikon"), home = file.deletingLastPathComponent(), old = try Data(contentsOf: file)
        let dry = args.flags.contains("trocken"), app = Profile.production.bundleIdentifier, key = LexiconSnapshot.key
        guard dry || !(appRuns ?? !NSRunningApplication.runningApplications(withBundleIdentifier: app).isEmpty)
        else { throw ToolError("FlowIQ läuft: erst beenden, oder --trocken für einen Probelauf") }
        let batch = try JSONDecoder().decode(Batch.self, from: Data(contentsOf: args.url("datei")))
        let tmp = URL.temporaryDirectory.appending(path: "flowiq-\(UUID())"), copy = tmp.appending(path: "lexikon.json")
        let fs = SafeFS(confinedTo: tmp), log = EventLog(directory: tmp, fs: fs)
        try fs.makeFolder(tmp)
        defer { log.attempt("import_cleanup") { try fs.delete(tmp) } }
        try fs.replace(copy, with: old)
        let store = LexiconStore(folder: tmp, fs: fs, log: log), families = await store.snapshot().families
        let entry = { (name: String) in
            await store.entries().first { $0.status == .confirmed && key($0.canonical) == key(name) } }
        var oracle = SpellOracle(), notes: [String] = [], counts: [String: Int] = [:]
        for e in batch.entries {
            let family = families.first { e.canonical.hasSuffix($0.anchorWritten) && e.canonical != $0.anchorWritten }
            if await entry(e.canonical) != nil { notes.append("doppelt: \(e.canonical)"); continue }
            try await store.apply(.confirmEntry(canonical: e.canonical, kind: e.kind ?? .name, family: family?.id))
            counts["Eintrag \(e.kind ?? .name)", default: 0] += 1
        }
        let paths = Paths(profile: home.path.contains("FlowIQ-Dev") ? .development : .production,
                          applicationSupport: home.deletingLastPathComponent().deletingLastPathComponent())
        let views = await DictationJournal(paths: paths, fs: fs, log: log).views()
        let stage = await store.stage(), off: Set<VariantStatus> = [.suspended, .retired]
        let before = Set(await store.entries().flatMap(\.hearingVariants).filter { off.contains($0.status) }.map(\.id))
        for v in batch.variants {  // the file is the owner's click (3.3) after the risk test, protected words included
            let text = (v.heard ?? []).joined(separator: " "), heard = CorrectionRules.pieces(of: text)
            let near = (v.context ?? []).flatMap(CorrectionRules.pieces), status = v.status ?? .probation
            let word = stage.isRealWord(heard, oracle.answer(stage.oracleQueries(for: Recognition(text: text))))
                || views.contains { j in heard.contains(where: j.protectedForms.contains) }  // dictionary or journal
            guard let e = await entry(v.canonical),  // the same form may stand once with and once without neighbours
                  !e.hearingVariants.contains(where: { $0.heard == heard && $0.context.isEmpty == near.isEmpty }),
                  case .applied = try await store.apply(.addVariant(entry: e.id, heard: heard, status: status,
                      protectedWord: word, context: near))
            else { notes.append("übersprungen (doppelt, kein Ziel, Dauerfall): \(text) → \(v.canonical)"); continue }
            counts["Variante \(status)" + (word ? ", geschütztes Wort" : ""), default: 0] += 1
        }
        let live = SafeFS(confinedTo: home), stamp = Int(Date().timeIntervalSince1970)  // the old file is kept
        if !dry { try live.claimNew(home.appending(path: "lexikon.vor-import-\(stamp).json"), with: old) }
        if !dry { try live.replace(file, with: Data(contentsOf: copy)) }
        try await store.runProbation(over: views)
        let list = await store.reviewList(), why = { (id: String) in list.last { $0.variantID == id }?.reason ?? "?" }
        notes += await store.entries().flatMap { e in
            e.hearingVariants.filter { off.contains($0.status) && !before.contains($0.id) }
                .map { "\($0.status) (\(why($0.id))): \($0.heard.joined(separator: " ")) → \(e.canonical)" } }
        return ["lexikon-import\(dry ? " (trocken)" : ""), Ladeprüfung über \(views.count) Diktate"]
            + counts.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" } + notes
    }
}
