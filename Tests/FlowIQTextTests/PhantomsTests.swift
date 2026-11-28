// Phantom "you" (28.11.): German dictations and live sections that are nothing but this word are dropped. Any
// other word keeps the text, and an English session is never touched.
import Testing
@testable import FlowIQText

struct PhantomsTests {
    @Test(arguments: ["you", "you.", "You", "You.", "YOU", " you ", "You!", "you you"])
    func aGermanTextOfNothingElseIsAPhantom(text: String) {
        #expect(Phantoms.isOnly(text, german: true))
        #expect(!Phantoms.isOnly(text, german: false), "English may mean it")
    }

    @Test(arguments: ["you know", "Thank you.", "Schreib you mit y", "du", "", "  ", ".", "Youtube", "your"])
    func aTextWithAnyOtherWordOrNoWordStays(text: String) {
        #expect(!Phantoms.isOnly(text, german: true))
    }
}
