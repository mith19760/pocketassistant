import Foundation

/// Recognises the voice commands "record" and "end".
enum CommandParser {
    struct Match {
        let isCommand: Bool
        /// Text that was spoken together with the command (command words removed).
        let remainder: String
    }

    private static let fillers: Set<String> = [
        "please", "ok", "okay", "hey", "now", "so", "um", "uh", "assistant", "pocket", "thanks", "thank", "you"
    ]

    private static let recordPhrases: [[String]] = [
        ["start", "recording"],
        ["start", "a", "recording"],
        ["record", "this"],
        ["take", "a", "note"],
        ["take", "note"],
        ["record"]
    ]

    private static let stopPhrases: [[String]] = [
        ["end", "recording"],
        ["stop", "recording"],
        ["end", "the", "recording"],
        ["stop", "the", "recording"],
        ["end"]
    ]

    private struct Token {
        let original: String
        let normalized: String
    }

    private static func tokens(_ text: String) -> [Token] {
        text.split(whereSeparator: { $0.isWhitespace }).compactMap { piece in
            let original = String(piece)
            let normalized = original.lowercased().filter { $0.isLetter || $0.isNumber }
            return normalized.isEmpty ? nil : Token(original: original, normalized: normalized)
        }
    }

    /// "record", "start recording", "record this", "take a note".
    /// Single-word "record" only counts when it is the whole phrase, so
    /// "record player history" still goes to the AI.
    static func recordCommand(_ text: String) -> Match {
        var words = tokens(text)
        while let first = words.first, fillers.contains(first.normalized) { words.removeFirst() }
        var trimmedEnd = words
        while let last = trimmedEnd.last, fillers.contains(last.normalized) { trimmedEnd.removeLast() }
        let core = trimmedEnd.map { $0.normalized }

        for phrase in recordPhrases {
            if core == phrase { return Match(isCommand: true, remainder: "") }
        }
        // Multi-word commands may be followed by the first words of the note.
        for phrase in recordPhrases where phrase.count >= 2 {
            if core.count > phrase.count, Array(core.prefix(phrase.count)) == phrase {
                let rest = words.dropFirst(phrase.count).map { $0.original }.joined(separator: " ")
                return Match(isCommand: true, remainder: cleanEdges(rest))
            }
        }
        return Match(isCommand: false, remainder: text)
    }

    /// "end", "end recording", "stop recording" — only when they are the LAST words
    /// of a phrase (the listener splits phrases at pauses), so "at the end of the day" never stops.
    static func stopCommand(_ text: String) -> Match {
        var words = tokens(text)
        while let last = words.last, fillers.contains(last.normalized) { words.removeLast() }
        let normalized = words.map { $0.normalized }
        for phrase in stopPhrases {
            if normalized.count >= phrase.count, Array(normalized.suffix(phrase.count)) == phrase {
                let rest = words.dropLast(phrase.count).map { $0.original }.joined(separator: " ")
                return Match(isCommand: true, remainder: cleanEdges(rest))
            }
        }
        return Match(isCommand: false, remainder: text)
    }

    private static func cleanEdges(_ s: String) -> String {
        s.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",;:-")))
    }
}
