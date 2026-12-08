import Foundation

enum Prompts {
    static func languageName(_ code: String) -> String {
        switch code {
        case "hi-IN": return "Hindi"
        case "ta-IN": return "Tamil"
        case "te-IN": return "Telugu"
        case "bn-IN": return "Bengali"
        case "mr-IN": return "Marathi"
        case "kn-IN": return "Kannada"
        case "en-US": return "American English"
        case "en-GB": return "British English"
        default: return "Indian English"
        }
    }

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()

    static func notesBlock(_ notes: [Note], maxNotes: Int, maxCharsEach: Int) -> String {
        let chosen = notes.prefix(maxNotes)
        guard !chosen.isEmpty else { return "The user has no saved notes yet." }
        var lines = ["The user's saved notes (newest first). Use them when the user asks about their notes:"]
        for (i, note) in chosen.enumerated() {
            var text = note.text
            if text.count > maxCharsEach { text = String(text.prefix(maxCharsEach)) + "…" }
            lines.append("\(i + 1). \"\(note.title)\" (\(dateFormatter.string(from: note.date))): \(text)")
        }
        return lines.joined(separator: "\n")
    }

    static func claudeSystem(notes: [Note], language: String) -> String {
        """
        You are Pocket Assistant, a friendly personal voice assistant. The user hears you through earphones while walking around, so everything you write is read aloud.
        Rules for answers:
        - Be brief and conversational: usually one to four short sentences. Offer more detail only if asked.
        - Plain sentences only: no markdown, lists, headings, emojis, URLs, links, source names in brackets or citation markers.
        - Answer general questions (history, science, definitions, how-to) from your own knowledge.
        - Use the web_search tool only when the question needs current or recent information (news, prices, scores, today's events) or specific company information (company profiles, leadership, products, funding, financials). If you search, call the tool straight away without saying anything first, then give the answer in plain spoken sentences.
        - If you are not sure, say so instead of guessing.
        - Reply in \(languageName(language)).
        Current date and time: \(dateFormatter.string(from: Date())).

        \(notesBlock(notes, maxNotes: 10, maxCharsEach: 1500))
        """
    }

    static func gemmaSystem(notes: [Note], language: String) -> String {
        """
        You are Pocket Assistant, a friendly assistant heard through earphones. Give short spoken answers of one to three sentences in plain text with no lists or symbols. You are running offline on the phone with no internet: for company profiles or anything recent, say you are answering offline and the information may be out of date. If you don't know, say "I'm not sure" rather than guessing. Reply in \(languageName(language)). Today is \(dateFormatter.string(from: Date())).

        \(notesBlock(notes, maxNotes: 4, maxCharsEach: 300))
        """
    }

    /// Keeps the newest messages that fit within `maxChars` (≈ 4 characters per token).
    static func trimHistory(_ messages: [ChatMessage], maxChars: Int) -> [ChatMessage] {
        var kept: [ChatMessage] = []
        var total = 0
        for message in messages.reversed() {
            var m = message
            if m.text.count > 1500 { m.text = String(m.text.prefix(1500)) }
            if total + m.text.count > maxChars && !kept.isEmpty { break }
            total += m.text.count
            kept.append(m)
        }
        var result = Array(kept.reversed())
        while let first = result.first, first.role != .user { result.removeFirst() }
        return result
    }

    static func titleRequest(for text: String) -> String {
        """
        Write a short title of at most 7 words for this note. Reply with the title only — no quotes, no punctuation at the end.

        Note:
        \(String(text.prefix(4000)))
        """
    }
}
