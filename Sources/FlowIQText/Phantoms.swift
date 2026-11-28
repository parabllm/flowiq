/// A word the recognizer makes up from silence or unclear speech (28.11.: 34 dictations were only "you", in 25 of
/// them real speech). German sessions only; a text with any other word stays. The list is this short on purpose.
public enum Phantoms {
    public static func isOnly(_ text: String, german: Bool) -> Bool {
        let words = text.lowercased().split { !$0.isLetter && !$0.isNumber }
        return german && !words.isEmpty && words.allSatisfy { $0 == "you" }
    }
}
