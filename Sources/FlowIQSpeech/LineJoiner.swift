/// Joins the committed live sections of one track into lines (28.11.: a line every 3 s, many of one word). A line
/// ends at a pause, at 400 characters, after 20 s, at another speaker's section and when its sink flushes.
public struct LineJoiner: Sendable {
    public static let pause = 1.5, maxLength = 400, maxAge = 20.0, idle = Duration.seconds(4)
    public private(set) var text = "", first = 0.0, fed = 0
    private var end = 0.0, speaker: String?
    public init() {}
    /// The lines this section closes, with their start second; what stays open is `text`, begun at `first`.
    public mutating func feed(_ s: LiveSegment) -> [(seconds: Double, text: String)] {
        guard let a = s.words.first?.start, let z = s.words.last?.end else { return [] }
        let ends = a - end >= Self.pause || a - first >= Self.maxAge || s.speaker != speaker
        var out = !text.isEmpty && ends ? flush() : []
        if text.isEmpty { first = a }
        (text, end, fed, speaker) = (text.isEmpty ? s.text : text + " " + s.text, z, fed + 1, s.speaker)
        if text.count >= Self.maxLength { out += flush() }
        return out
    }
    public mutating func flush() -> [(seconds: Double, text: String)] {
        defer { text = "" }
        return text.isEmpty ? [] : [(first, text)]
    }
}
