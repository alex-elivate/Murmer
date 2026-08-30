import Foundation

/// Cleans up raw dictation output before it gets typed:
/// strips filler words, collapses stammered repeats, and tidies punctuation.
enum TextCleaner {

    static func clean(_ raw: String) -> String {
        var text = raw

        // Filler / pausing language, absorbing surrounding commas and periods.
        text = replacing(text, "(?i)(?:,\\s*)?\\b(um+|uh+m*|erm+|er|ah+|hmm+|mhm+|mm+)\\b[,.]?\\s*", " ")

        // Stammered repeats: "I I think" -> "I think", "the the" -> "the".
        text = replacing(text, "(?i)\\b(\\w+)(?:\\s+\\1\\b)+", "$1")

        // Punctuation orphaned by the removals above.
        text = replacing(text, "\\s+([,.!?;:])", "$1")
        text = replacing(text, ",{2,}", ",")
        text = replacing(text, "\\.{2,}", ".")
        text = replacing(text, "\\s{2,}", " ")

        // Leading punctuation left behind when a sentence started with a filler.
        text = replacing(text, "^[\\s,.;:!?]+", "")

        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return capitalizeSentences(text)
    }

    private static func replacing(_ text: String, _ pattern: String, _ template: String) -> String {
        text.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
    }

    /// Uppercases the first letter of each sentence without lowercasing anything else.
    private static func capitalizeSentences(_ text: String) -> String {
        var result = ""
        var capitalizeNext = true
        for character in text {
            if capitalizeNext, character.isLetter {
                result.append(contentsOf: character.uppercased())
                capitalizeNext = false
            } else {
                result.append(character)
                if character == "." || character == "!" || character == "?" {
                    capitalizeNext = true
                }
            }
        }
        return result
    }
}
