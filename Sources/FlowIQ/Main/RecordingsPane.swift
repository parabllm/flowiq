import AppKit
import SwiftUI

/// One call, room or device transcript as the list shows it, read from the vault file's header only.
nonisolated struct RecordingRow: Sendable, Equatable, Identifiable {
    enum Post: Hashable, Sendable { case local, waiting, paused, running, done, marked }
    let url: URL, date: Date, kind: String, duration: String, language: String, live: String, post: Post
    let audio: URL?
    var hasAudio = false  // the audio the header names is still there: only then a (new) precise version can start
    var id: URL { url }
    var seconds: Double { duration.split(separator: ":").reduce(0) { $0 * 60 + (Double($1) ?? 0) } }
    /// The header keys of the vault contract (A.9, M.10): phase, after-run mark, pipeline, live source.
    static func read(_ url: URL) -> RecordingRow? {
        guard let head = FileManager.default.contents(atPath: url.path).map({ String(decoding: $0.prefix(4096),
                                                                                       as: UTF8.self) }),
              head.hasPrefix("---") else { return nil }
        var f: [String: String] = [:]
        for line in head.split(separator: "\n").dropFirst() {
            if line == "---" { break }
            if let c = line.firstIndex(of: ":"), !line.hasPrefix(" ") {
                f[String(line[..<c])] = line[line.index(after: c)...].trimmingCharacters(in: .whitespaces)
            }
        }
        let name = url.deletingPathExtension().lastPathComponent, stamp = String(name.prefix(15))
        let n = stamp.split(separator: "-").map { Int($0) ?? 0 }, hm = n.count == 4 ? n[3] : 0
        let date = n.count == 4 ? Calendar.current.date(from: DateComponents(year: n[0], month: n[1], day: n[2],
            hour: hm / 100, minute: hm % 100)) ?? .distantPast : .distantPast
        let kind = name.contains("-call") ? "Call" : name.contains("dvt1600") || name.contains("zephyr") ? "Rekorder"
            : "Raum"
        let phase = f["panotti_phase"] ?? "", mark = f["nachlauf"] ?? ""
        let post: Post = phase == "live-stream" ? .running : mark == "wartet" ? .waiting : mark == "angehalten"
            ? .paused : phase == "final-elevenlabs" ? .done : .local
        let live = (f["live_quelle"] ?? "").hasPrefix("elevenlabs") ? "Mitschrift über ElevenLabs"
            : "Mitschrift auf dem Mac"
        let source = f["quelle"].map { URL(filePath: $0) }
        let audio = source.map { kind == "Call" ? $0.appending(path: "mikrofon.m4a") : $0 }
        return RecordingRow(url: url, date: date, kind: kind, duration: f["dauer"] ?? "–",
                            language: (f["sprache"] ?? "de").hasPrefix("en") ? "Englisch" : "Deutsch",
                            live: live, post: post, audio: audio,
                            hasAudio: source.map { FileManager.default.fileExists(atPath: $0.path) } ?? false)
    }
    /// The cloud state of one row in words (v1.3.1): `nur Mac`, `markiert, wartet (Platz n)`, `läuft`, `fertig`,
    /// `angehalten: <Grund>`. `place` and `hold` come from the queue; `phase` and `mark` from the header.
    static func cloudWord(_ post: Post, place: Int?, hold: String?) -> String {
        switch post {
        case .local: "nur Mac"
        case .marked: place.map { "markiert, wartet (Platz \($0))" } ?? "markiert, wartet"
        case .waiting: place.map { "wartet (Platz \($0))" } ?? "wartet"
        case .running: "läuft"
        case .done: "fertig"
        case .paused: "angehalten: " + (hold ?? "Grund unbekannt")
        }
    }
}

/// Aufnahmen: newest first from the transcript folder and its archive.
@MainActor @Observable
final class RecordingsModel {
    @ObservationIgnored var folder: URL?
    @ObservationIgnored var retry: (RecordingRow) async -> Void = { _ in }
    /// One after-run now, also for a file that ended local; service and model for this run only.
    @ObservationIgnored var postNow: (RecordingRow, PostService?, String?) async -> Void = { _, _, _ in }
    /// The queue's view (v1.3.1): the place of each waiting file and why a file is `angehalten`.
    @ObservationIgnored var cloudState: () async -> ([String: CloudPlace], [String: String]) = { ([:], [:]) }
    @ObservationIgnored var models: [OpenRouterModel] = []
    var rows: [RecordingRow] = []
    var note = ""
    var asking: RecordingRow?  // "Neu mit ElevenLabs" over more than 30 minutes asks first
    /// A finished precise version once more over ElevenLabs; the file is replaced in place as in any after-run.
    func renew(_ row: RecordingRow, confirmed: Bool = false) async {
        if !confirmed, HistoryModel.renewQuestion(count: 1, seconds: row.seconds) != nil { return asking = row }
        asking = nil
        await postNow(row, .elevenLabs, nil)
    }
    init(folder: URL? = nil) { self.folder = folder }
    func load() async {
        guard let folder else { return }
        rows = await Task.detached { Self.scan(folder) }.value
    }
    nonisolated static func scan(_ folder: URL) -> [RecordingRow] {
        [folder, folder.appending(path: "archive", directoryHint: .isDirectory)].flatMap { dir -> [RecordingRow] in
            let urls: [URL]
            do { urls = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) } catch {
                return []  // a missing archive folder lists nothing
            }
            return urls.filter { $0.pathExtension == "md" }.compactMap(RecordingRow.read)
        }
        .sorted { $0.date > $1.date }
    }
    /// One plain line above the list (v1.3.1): how many recordings wait and their hours of audio.
    nonisolated static func summary(rows: [RecordingRow], places: [String: CloudPlace]) -> String {
        let waiting = rows.filter { places[$0.url.path] != nil }
        let hours = waiting.reduce(0.0) { $0 + $1.seconds } / 3600
        let h = hours.formatted(.number.precision(.fractionLength(1)).locale(Locale(identifier: "de_DE")))
        return "\(waiting.count) Aufnahmen warten · \(h) h Ton"
    }
    func play(_ row: RecordingRow) {
        let played = row.audio.flatMap { NSSound(contentsOf: $0, byReference: true)?.play() } ?? false
        if !played { note = "Kein Audio da." }
    }
}

struct RecordingsPane: View {
    @Bindable var model: RecordingsModel
    @Bindable var app: AppModel
    @State private var places: [String: CloudPlace] = [:]
    @State private var holds: [String: String] = [:]
    var body: some View {
        let t = FlowIQTheme.self
        VStack(alignment: .leading, spacing: t.Spacing.s8) {
            ForEach(app.ui.running, id: \.kind) { r in  // a running recording first, where one looks for it
                Text("\(r.kind.rawValue) läuft seit \(Int(Date().timeIntervalSince(r.started) / 60)) Min.")
                    .textStyle(t.Font.caption).padding(t.Spacing.s8).frame(maxWidth: .infinity, alignment: .leading)
                    .background(t.Color.accentTint, in: RoundedRectangle(cornerRadius: t.Radius.md))
            }
            if !model.note.isEmpty { Text(model.note).textStyle(t.Font.micro, t.Color.textMuted) }
            if model.rows.isEmpty {
                Text("Noch keine Aufnahmen. ⌘⌥U startet einen Call, ⌘⌥R einen Raum.")
                    .textStyle(t.Font.caption, t.Color.textMuted)
            } else {
                Text(RecordingsModel.summary(rows: model.rows, places: places))
                    .textStyle(t.Font.micro, t.Color.textMuted)
                ScrollView {
                    let days = Dictionary(grouping: model.rows) { Calendar.current.startOfDay(for: $0.date) }
                    LazyVStack(alignment: .leading, spacing: t.Spacing.s4) {
                        ForEach(days.keys.sorted(by: >), id: \.self) { day in
                            let rows = days[day] ?? []
                            Text(HistoryModel.dayTitle(day)).textStyle(t.Font.label, t.Color.textMuted)
                                .padding(.top, t.Spacing.s6)
                            VStack(spacing: 0) {
                                ForEach(Array(rows.enumerated()), id: \.element.id) { n, r in
                                    row(r, last: n == rows.count - 1)
                                }
                            }
                            .card()
                        }
                    }
                    .padding(.bottom, t.Main.inset)
                }
            }
        }
        .padding(.horizontal, t.Main.inset)
        .task {
            await refresh()
            await model.load()
        }
        .sheet(isPresented: Binding(get: { model.asking != nil }, set: { if !$0 { model.asking = nil } })) {
            let r = model.asking, ask = HistoryModel.renewQuestion(count: 1, seconds: r?.seconds ?? 0, recording: true)
            DeleteConfirm(count: 1, onDelete: { Task { if let r { await model.renew(r, confirmed: true) } } },
                          onCancel: { model.asking = nil }, renew: ask)
        }
    }
    private func refresh() async {
        (places, holds) = await model.cloudState()
    }
    private func row(_ r: RecordingRow, last: Bool) -> some View {
        let t = FlowIQTheme.self, failed = r.post == .paused
        let place = places[r.url.path]
        let post = place?.marked == true && r.post == .waiting ? .marked : r.post  // the queue knows the mark
        let state = RecordingRow.cloudWord(post, place: place?.place, hold: holds[r.url.path])
        return HStack(spacing: t.Spacing.s10) {
            VStack(alignment: .leading, spacing: 0) {
                Text("\(r.kind) · \(r.date, format: .dateTime.hour().minute())")
                    .textStyle(t.Font.caption)
                Text([r.duration, r.language, state].joined(separator: " · "))
                    .textStyle(t.Font.micro, failed ? t.Color.warningText : t.Color.textMuted)
            }
            Spacer()
            if failed || r.post == .waiting || r.post == .local && r.hasAudio {
                Button(failed ? "Erneut versuchen" : "Genauere Fassung starten") {
                    Task { r.post == .local ? await model.postNow(r, nil, nil) : await model.retry(r) }
                }
                .buttonStyle(FlowButton()).fixedSize()
            }
            Button { model.play(r) } label: { Image(systemName: "play.fill") }.buttonStyle(.plain)
                .help("Abspielen").accessibilityLabel("Abspielen")
            Button { NSWorkspace.shared.open(r.url) } label: { Image(systemName: "doc.text") }.buttonStyle(.plain)
                .help("Transkript öffnen").accessibilityLabel("Transkript öffnen")
            Menu {
                Button("Im Finder zeigen") { NSWorkspace.shared.activateFileViewerSelecting([r.url]) }
                if r.post == .done && r.hasAudio { Button("Neu mit ElevenLabs") { Task { await model.renew(r) } } }
                Menu("Genauere Fassung nur diesmal über") {  // the setting stays as it is
                    Button("ElevenLabs") { Task { await model.postNow(r, .elevenLabs, nil) } }
                    ForEach(model.models, id: \.id) { m in
                        Button("OpenRouter · \(m.name)") { Task { await model.postNow(r, .openRouter, m.id) } }
                    }
                }
            } label: { Image(systemName: "ellipsis") }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                .help("Weitere Aktionen: im Finder zeigen, genauere Fassung über einen anderen Dienst")
                .accessibilityLabel("Weitere Aktionen")
        }
        .foregroundStyle(t.Color.textMuted).padding(.horizontal, t.Spacing.s10).padding(.vertical, t.Spacing.s4)
        .frame(minHeight: t.Main.row + t.Spacing.s4)
        .overlay(alignment: .bottom) { Hairline(hidden: last) }
    }
}
