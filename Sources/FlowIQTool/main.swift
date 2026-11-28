// flowiq-tool (A.13): offline corpus commands; console numbers and paths only, text only through SafeFS.

let args = Args(CommandLine.arguments)
do {
    switch args.command {
    case "replay": try Replay.run(args)
    case "schutzliste": try ProtectionList.run(args)
    case "erkennen": try await Recognize.run(args)
    case "nachlauf-vergleich": try await Compare.run(args)
    case "desktop-probe": try await DesktopProbe.run(args)
    case "lexikon-import": print(try await LexiconImport.run(args).joined(separator: "\n"))
    default: throw ToolError("replay, schutzliste, erkennen, nachlauf-vergleich, desktop-probe, lexikon-import (A.13)")
    }
} catch {
    let known = error as? ToolError
    FileHandle.standardError.write(Data("flowiq-tool: \(known?.text ?? "\(error)")\n".utf8))
    exit(known == nil ? 1 : 64)
}

/// `schutzliste --history <json> [--wurzel <ordner>]`: freezes the system dictionary's answers (P1).
enum ProtectionList {
    static func run(_ args: Args) throws {
        let stage = TextStage(lexicon: LexiconSnapshot(entries: [], families: []),
                              protection: FrozenWordSet(german: [], english: []), config: TextStageConfig())
        var queries = Set<OracleQuery>()
        for row in try loadHistory(args.url("history")) {
            if let text = row[args.values["rohtext"] ?? "rawText"] as? String {
                queries.formUnion(stage.oracleQueries(for: Recognition(text: text)))
            }
        }
        var oracle = SpellOracle()
        let answers = oracle.answer(queries), url = try Output(args, "schutzliste").json("schutzliste.json",
                                                       FrozenWordSet(german: [], english: []).adding(answers))
        print("schutzliste: fragen=\(queries.count) bekannt=\(answers.known.values.filter { $0 }.count)")
        print("datei: \(url.path)")
    }
}
