import Testing
@testable import ArchiveCore

@Suite struct TextFoldingTests {
    private func marked(_ words: [String], in text: String) -> [String] {
        TextFolding.matches(of: words, in: text).map { String(text[$0]) }
    }

    @Test(arguments: [
        ("Rødkål", "rodkal"), ("ÆRØ", "aero"), ("José", "jose"), ("STRASSE", "strasse"), ("2 TICKETS\r\nok", "2 tickets\r\nok"),
    ])
    func folds(text: String, folded: String) {
        #expect(TextFolding.fold(text) == folded)
    }

    @Test func rangesPointIntoTheOriginal() {
        #expect(marked(["aer"], in: "På Ærø") == ["Ær"])
        #expect(marked(["lighthouse"], in: "🚲 2 tickets Lighthouse, LIGHTHOUSE") == ["Lighthouse", "LIGHTHOUSE"])
    }

    @Test func marksOnlyWhatSearchFinds() {
        #expect(marked(["in", "april"], in: "lighthouse in April, inside") == ["in", "April"])
        #expect(marked(["灯塔"], in: "我们要去灯塔吗") == ["灯塔"])
    }

    @Test func marksNothingWhenAWordIsMissing() {
        #expect(marked(["boat", "9001"], in: "Boat 9000 EUR/week") == [])
        #expect(marked(["boat", "9001"], in: "Boat 9001 EUR/week") == ["Boat", "9001"])
    }

    @Test func noWordsNoRanges() {
        #expect(TextFolding.matches(of: [], in: "text").isEmpty)
    }
}
