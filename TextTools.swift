import Foundation

/// Splits streamed AI text into complete sentences so speech can start early.
struct SentenceSplitter {
    private var buffer = ""
    private static let terminators: Set<Character> = [".", "!", "?", "।", "\n"]

    mutating func add(_ text: String) -> [String] {
        buffer += text
        var sentences: [String] = []
        var searchStart = buffer.startIndex

        while searchStart < buffer.endIndex,
              let idx = buffer[searchStart...].firstIndex(where: { Self.terminators.contains($0) }) {
            let next = buffer.index(after: idx)
            if buffer[idx] != "\n" {
                // Need to see the following character to know the sentence really ended
                // (avoids splitting "3.5" or "e.g.x").
                guard next < buffer.endIndex else { break }
                guard buffer[next].isWhitespace else { searchStart = next; continue }
            }
            let candidate = String(buffer[..<next]).trimmingCharacters(in: .whitespacesAndNewlines)
            // Very short pieces ending in "." are usually abbreviations ("Dr.", "No.").
            if buffer[idx] == "." && candidate.count < 12 {
                searchStart = next
                continue
            }
            if !candidate.isEmpty { sentences.append(candidate) }
            buffer = String(buffer[next...])
            searchStart = buffer.startIndex
        }

        // A very long run without punctuation: break at a comma so speech doesn't stall.
        if buffer.count > 220, let comma = buffer.lastIndex(where: { $0 == "," || $0 == ";" }) {
            let next = buffer.index(after: comma)
            let piece = String(buffer[..<next]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !piece.isEmpty { sentences.append(piece) }
            buffer = String(buffer[next...])
        }
        return sentences
    }

    mutating func flush() -> String? {
        let rest = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        buffer = ""
        return rest.isEmpty ? nil : rest
    }
}

enum SpeechText {
    /// Removes things that sound bad when read aloud: URLs, markdown, citation markers.
    static func clean(_ text: String) -> String {
        var s = text
        s = s.replacingOccurrences(of: #"\[([^\]]+)\]\([^)]+\)"#, with: "$1", options: .regularExpression) // [text](url)
        s = s.replacingOccurrences(of: #"https?://\S+"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"www\.\S+"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\[\d+(,\s*\d+)*\]"#, with: "", options: .regularExpression)      // [1], [2, 3]
        s = s.replacingOccurrences(of: #"</?[a-zA-Z_]+[^>]*>"#, with: "", options: .regularExpression)    // <cite> tags
        s = s.replacingOccurrences(of: #"[*#`_>|~]"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"^\s*[-•]\s+"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Makes an AI-generated title tidy: one line, no quotes, max 7 words.
    static func cleanTitle(_ raw: String) -> String? {
        let firstLine = raw.split(whereSeparator: { $0.isNewline }).first.map(String.init) ?? ""
        var t = clean(firstLine)
        t = t.trimmingCharacters(in: CharacterSet(charactersIn: "\"'“”‘’.:- "))
        if t.lowercased().hasPrefix("title") {
            t = String(t.dropFirst(5)).trimmingCharacters(in: CharacterSet(charactersIn: ":- "))
        }
        let words = t.split(separator: " ").prefix(7)
        let result = words.joined(separator: " ")
        return result.isEmpty ? nil : result
    }

    static func fallbackTitle(from text: String) -> String {
        let words = text.split(whereSeparator: { $0.isWhitespace }).prefix(6).joined(separator: " ")
        return words.isEmpty ? "Untitled note" : words
    }

    static func duration(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
