// Live lines (28.11.): before, every section Apple committed (one every 3 s) became its own line, many of one
// word. Sections of one speaker are now joined until a pause, a length or an age ends the line. Invented words.
import FlowIQCore
import Testing
@testable import FlowIQSpeech

struct LineJoinerTests {
    /// One section: words of 0.2 s without gaps from `start`.
    private func section(_ words: String, at start: Double) -> LiveSegment {
        LiveSegment(words: words.split(separator: " ").enumerated().map { n, w in
            TimedWord(text: String(w), start: start + Double(n) * 0.2, end: start + Double(n + 1) * 0.2,
                      confidence: nil)
        }, speaker: nil)
    }
    private func texts(_ lines: [(seconds: Double, text: String)]) -> [String] { lines.map(\.text) }

    @Test func sectionsCloseTogetherBecomeOneLineWithTheFirstTime() {
        var joiner = LineJoiner()
        #expect(joiner.feed(section("ja", at: 3.0)).isEmpty)  // 3.0 to 3.2
        #expect(joiner.feed(section("genau so", at: 3.5)).isEmpty)  // 0.3 s after the last word
        #expect(joiner.feed(section("machen wir das", at: 4.2)).isEmpty)
        #expect(joiner.text == "ja genau so machen wir das")
        let lines = joiner.flush()
        #expect(texts(lines) == ["ja genau so machen wir das"] && lines.first?.seconds == 3.0)
        #expect(joiner.flush().isEmpty && joiner.text.isEmpty)
    }

    @Test func aPauseStartsANewLine() {
        var joiner = LineJoiner()
        _ = joiner.feed(section("erster Gedanke", at: 0))  // ends at 0.4
        let closed = joiner.feed(section("zweiter Gedanke", at: 0.4 + LineJoiner.pause))
        #expect(texts(closed) == ["erster Gedanke"] && closed.first?.seconds == 0)
        #expect(joiner.text == "zweiter Gedanke" && joiner.first == 0.4 + LineJoiner.pause)
        _ = joiner.feed(section("geht weiter", at: 2.3 + LineJoiner.pause - 0.1))  // just under the pause
        #expect(joiner.text == "zweiter Gedanke geht weiter")
    }

    @Test func aLongLineEndsAtItsLengthAndAnOldOneAtItsAge() {
        var joiner = LineJoiner(), closed: [String] = []
        let twenty = "eins zwei drei vier"  // 19 characters, 0.8 s
        for n in 0..<25 { closed += texts(joiner.feed(section(twenty, at: Double(n) * 0.8))) }
        #expect(closed.count == 1 && closed[0].count >= LineJoiner.maxLength && closed[0].count < 420)
        var slow = LineJoiner()
        _ = slow.feed(section("a", at: 0))
        for n in 1...19 { #expect(slow.feed(section("b", at: Double(n))).isEmpty) }  // gaps of 0.8 s, no pause
        #expect(texts(slow.feed(section("c", at: LineJoiner.maxAge))).first?.hasPrefix("a b b") == true)
        #expect(slow.text == "c")
    }

    /// The acceptance of the point: no word is lost against the sum of the sections, and far fewer lines.
    @Test func noWordIsLostAndThereAreFarFewerLines() {
        var joiner = LineJoiner(), lines: [String] = [], all: [String] = []
        for n in 0..<100 {  // a section every 3 s as Apple commits them, 2.4 s of speech each
            let words = (0..<12).map { "w\(n)-\($0)" }.joined(separator: " ")
            let s = section(words, at: Double(n) * 3)
            all.append(s.text)
            lines += texts(joiner.feed(s))
        }
        lines += texts(joiner.flush())
        #expect(lines.joined(separator: " ") == all.joined(separator: " "))
        #expect(lines.count * 3 <= 100)
    }

    /// Review K5: a cloud source tells several speakers apart on one track; two people never share a line.
    @Test func anotherSpeakerStartsANewLineWithoutAPause() {
        var joiner = LineJoiner()
        let by = { (who: String?, s: LiveSegment) in LiveSegment(words: s.words, speaker: who) }
        _ = joiner.feed(by("Gegenseite (A)", section("wie sehen Sie das", at: 0)))
        #expect(joiner.feed(by("Gegenseite (A)", section("im Einzelnen", at: 0.9))).isEmpty)
        let closed = joiner.feed(by("Gegenseite (B)", section("ganz anders", at: 1.4)))
        #expect(texts(closed) == ["wie sehen Sie das im Einzelnen"] && joiner.text == "ganz anders")
    }

    @Test func aSectionWithoutWordsChangesNothing() {
        var joiner = LineJoiner()
        _ = joiner.feed(section("bleibt", at: 1))
        #expect(joiner.feed(LiveSegment(words: [], speaker: nil)).isEmpty && joiner.text == "bleibt" && joiner.fed == 1)
    }
}
