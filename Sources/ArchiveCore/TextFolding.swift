import Foundation

/// Search ignores case and accents: "Rødkål" and "rodkal" are the same word.
public enum TextFolding {
    private static let locale = Locale(identifier: "en_US_POSIX")

    public static func fold(_ text: String) -> String {
        var folded = ""
        for character in text { folded += fold(character) }
        return folded
    }

    /// Where `words`, already folded, are found by a search: whole words, the last one also as the start of a word.
    /// Nothing when one of them is missing, because then the text is not a hit.
    public static func matches(of words: [String], in text: String) -> [Range<String.Index>] {
        var folded: [Character] = []
        var origins: [String.Index] = []
        for index in text.indices {
            for character in fold(text[index]) {
                folded.append(character)
                origins.append(index)
            }
        }
        let anywhere = words.contains(where: hasNoSpaces)
        func isWord(at position: Int) -> Bool {
            folded.indices.contains(position) && isWordCharacter(folded[position])
        }

        var ranges: [Range<String.Index>] = []
        for (number, word) in words.enumerated() {
            let word = Array(word)
            guard !word.isEmpty, word.count <= folded.count else { return [] }
            let before = ranges.count
            var start = 0
            while start <= folded.count - word.count {
                let end = start + word.count
                let isLast = number == words.count - 1
                if folded[start..<end].elementsEqual(word),
                   anywhere || (!isWord(at: start - 1) && (isLast || !isWord(at: end))) {
                    ranges.append(origins[start]..<text.index(after: origins[end - 1]))
                    start = end
                } else {
                    start += 1
                }
            }
            if ranges.count == before { return [] }
        }
        return ranges.sorted { $0.lowerBound < $1.lowerBound }
    }

    static func isWordCharacter(_ character: Character) -> Bool {
        character.isLetter || character.isNumber
    }

    /// Chinese, Japanese, Korean, Thai, Lao, Khmer and Myanmar, where a word can start anywhere.
    static func hasNoSpaces(_ text: String) -> Bool {
        text.unicodeScalars.contains {
            switch $0.value {
            case 0x0E00...0x0EFF, 0x1000...0x109F, 0x1100...0x11FF, 0x1780...0x17FF, 0x3040...0x30FF,
                 0x3130...0x318F, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xAC00...0xD7AF, 0xF900...0xFAFF,
                 0x20000...0x3FFFF: true
            default: false
            }
        }
    }

    private static func fold(_ character: Character) -> String {
        let lower = character.lowercased()
        if character.isASCII { return lower }
        return lower.replacing("æ", with: "ae").replacing("ø", with: "o")
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: locale)
    }
}
