import Foundation
import Testing
@testable import flowiq_tool

/// `lexikon-import` on an artificial lexicon with one family, one entry and a one-line journal: what it adds,
/// what it skips, the backup, the dry run and the refusal while the app runs. Invented names, common nouns as
/// the "real words".
struct LexiconImportTests {
    let root = FileManager.default.temporaryDirectory.appending(path: "flowiq-import-test-\(UUID().uuidString)")
    var folder: URL { root.appending(path: "FlowIQ-Dev/lexikon") }
    var file: URL { folder.appending(path: "lexikon.json") }

    private func prepare() throws -> [String] {
        let journal = root.appending(path: "FlowIQ-Dev/diktate")
        for f in [folder, journal] { try FileManager.default.createDirectory(at: f, withIntermediateDirectories: true) }
        try Data("""
            {"version": 7, "entries": [
              {"id": "e-sorbal", "canonical": "Sorbal", "kind": "name", "spokenForms": [], "status": "confirmed",
               "origin": "seed", "compound": "hyphen", "counters": {"benefit": 0, "harm": 0}, "createdAt": 0,
               "hearingVariants": [{"id": "v-alt", "heard": ["zorbal"], "context": [], "status": "active",
                                    "origin": "corpus", "replacesProtectedWord": false,
                                    "counters": {"benefit": 0, "harm": 0}}]}],
             "families": [{"id": "iq", "anchorWritten": "IQ", "anchorSpoken": [], "join": "concatenated"}],
             "familiar": [], "changes": [], "review": [], "cases": [], "reports": []}
            """.utf8).write(to: file)
        try Data("""
            {"event": "recognized", "id": "d1", "ts": 86400, "recognizer_text": "der wagen kommt", "final_text": \
            "der wagen kommt", "interventions": [], "protected": ["der", "wagen", "kommt"]}

            """.utf8).write(to: journal.appending(path: "journal-2026-11.jsonl"))
        let batch = root.appending(path: "import.json")
        try Data("""
            {"note": "künstlich", "entries": [
              {"canonical": "NapIQ", "kind": "name"}, {"canonical": "Quendri", "kind": "term"},
              {"canonical": "QDR", "kind": "acronym"}, {"canonical": "sorbal", "kind": "name"}],
             "variants": [
              {"canonical": "Quendri", "heard": ["Kwendri"], "context": [], "status": "active"},
              {"canonical": "Quendri", "heard": ["kwen", "drix"], "status": "active"},
              {"canonical": "Sorbal", "heard": ["zorbal"], "context": [], "status": "active"},
              {"canonical": "Quendri", "heard": ["Tisch"], "context": [], "status": "probation"},
              {"canonical": "Quendri", "heard": ["haus"], "context": ["Im"], "status": "active"},
              {"canonical": "Quendri", "heard": ["wagen"], "context": [], "status": "active"},
              {"canonical": "Quendri", "heard": ["haus"], "context": [], "status": "probation"},
              {"canonical": "Quendri", "heard": ["Haus"], "context": ["am"], "status": "active"},
              {"canonical": "Quendri", "heard": ["dorf"], "context": ["im"], "status": "active"},
              {"canonical": "Nirgends", "heard": ["nirgendz"], "context": [], "status": "active"}]}
            """.utf8).write(to: batch)
        return ["flowiq-tool", "lexikon-import", "--lexikon", file.path, "--datei", batch.path]
    }
    private func cleanup() {
        do { try FileManager.default.removeItem(at: root) } catch { Issue.record("cleanup failed: \(error)") }
    }
    private func backups() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix("lexikon.vor-import-") }
    }

    @Test func itRefusesWhileTheAppRunsAndTheDryRunWritesNothing() async throws {
        defer { cleanup() }
        let argv = try prepare(), old = try Data(contentsOf: file)
        await #expect(throws: ToolError.self) { try await LexiconImport.run(Args(argv), appRuns: true) }
        let lines = try await LexiconImport.run(Args(argv + ["--trocken"]), appRuns: true)
        #expect(try Data(contentsOf: file) == old && backups().isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["lexikon.json"])
        #expect(lines.first == "lexikon-import (trocken), Ladeprüfung über 1 Diktate")
        #expect(lines.contains("Eintrag name: 1") && lines.contains("Variante active: 2"), "the same summary")
        #expect(lines.last == "übersprungen (doppelt, kein Ziel, Dauerfall): nirgendz → Nirgends", "nothing stilled")
    }

    @Test func itAddsEntriesAndVariantsAsClicksKeepsTheOldFileAndReportsWhatTheLoadCheckStills() async throws {
        defer { cleanup() }
        let argv = try prepare(), old = try Data(contentsOf: file)
        let lines = try await LexiconImport.run(Args(argv), appRuns: false)
        #expect(Array(lines.dropFirst()) == [
            "Eintrag acronym: 1", "Eintrag name: 1", "Eintrag term: 1", "Variante active: 2",
            "Variante active, geschütztes Wort: 3", "Variante probation, geschütztes Wort: 2", "doppelt: sorbal",
            "übersprungen (doppelt, kein Ziel, Dauerfall): zorbal → Sorbal",
            "übersprungen (doppelt, kein Ziel, Dauerfall): Haus → Quendri",
            "übersprungen (doppelt, kein Ziel, Dauerfall): nirgendz → Nirgends"])
        let kept = try backups()
        #expect(kept.count == 1 && kept[0].hasSuffix(".json"))
        #expect(try Data(contentsOf: folder.appending(path: try #require(kept.first))) == old)
        let object = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        let entries = try #require(object["entries"] as? [[String: Any]])
        let by = Dictionary(entries.map { ($0["canonical"] as? String ?? "", $0) }) { a, _ in a }
        #expect(entries.count == 4 && by["Sorbal"]?["origin"] as? String == "seed", "the duplicate changed nothing")
        #expect(by["NapIQ"]?["family"] as? String == "iq" && by["Quendri"]?["family"] == nil)
        #expect(by["QDR"]?["kind"] as? String == "acronym" && by["Quendri"]?["kind"] as? String == "term")
        for name in ["NapIQ", "Quendri", "QDR"] {
            let e = try #require(by[name])
            #expect(e["status"] as? String == "confirmed" && e["origin"] as? String == "userClick")
            #expect(e["compound"] as? String == "hyphen" && (e["id"] as? String)?.hasPrefix("u-") == true)
        }
        let variants = try #require(by["Quendri"]?["hearingVariants"] as? [[String: Any]])
        let flat = variants.map { v in
            [(v["heard"] as? [String] ?? []).joined(separator: " "), (v["context"] as? [String] ?? []).joined(),
             v["status"] as? String ?? "", String(v["replacesProtectedWord"] as? Bool ?? false)].joined(separator: "|")
        }
        #expect(flat == ["kwendri||active|false", "kwen drix||active|false", "tisch||probation|true",
                         "haus|im|active|true", "wagen||active|true", "haus||probation|true", "dorf|im|active|true"],
                "the file is the owner's click, a protected word too; the file gets the import alone")
        #expect(variants.allSatisfy { ($0["id"] as? String)?.hasPrefix("v-") == true
            && $0["origin"] as? String == "userClick" && ($0["counters"] as? [String: Any])?["benefit"] as? Int == 0 })
        #expect((by["Sorbal"]?["hearingVariants"] as? [[String: Any]])?.count == 1)
        let kinds = (object["changes"] as? [[String: Any]] ?? []).compactMap { $0["kind"] as? String }
        #expect(kinds == Array(repeating: "entry_confirmed", count: 3) + Array(repeating: "variant_added", count: 7))
        #expect(object["version"] as? Int == 17, "one version per change, as in the app")
    }
}
