import Foundation
import Combine

struct Note: Identifiable, Codable, Equatable, Hashable {
    var id: UUID
    var date: Date
    var duration: TimeInterval
    var title: String
    var text: String
}

/// Saves each note as its own JSON file in Documents/Notes,
/// which you can also see in the iPhone Files app (On My iPhone > Pocket Assistant).
@MainActor
final class NotesStore: ObservableObject {
    @Published private(set) var notes: [Note] = []   // newest first

    private let folder: URL
    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()
    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        folder = docs.appendingPathComponent("Notes", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        load()
    }

    private func fileURL(for id: UUID) -> URL {
        folder.appendingPathComponent("\(id.uuidString).json")
    }

    func load() {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        var loaded: [Note] = []
        for file in files where file.pathExtension.lowercased() == "json" {
            if let data = try? Data(contentsOf: file), let note = try? decoder.decode(Note.self, from: data) {
                loaded.append(note)
            }
        }
        notes = loaded.sorted { $0.date > $1.date }
    }

    @discardableResult
    func add(text: String, duration: TimeInterval) -> Note {
        let note = Note(id: UUID(), date: Date(), duration: duration,
                        title: SpeechText.fallbackTitle(from: text), text: text)
        notes.insert(note, at: 0)
        write(note)
        return note
    }

    func update(_ note: Note) {
        if let i = notes.firstIndex(where: { $0.id == note.id }) {
            notes[i] = note
        }
        write(note)
    }

    func setTitle(_ title: String, for id: UUID) {
        guard var note = notes.first(where: { $0.id == id }) else { return }
        note.title = title
        update(note)
    }

    func delete(_ note: Note) {
        notes.removeAll { $0.id == note.id }
        try? FileManager.default.removeItem(at: fileURL(for: note.id))
    }

    func recent(_ count: Int) -> [Note] {
        Array(notes.prefix(count))
    }

    private func write(_ note: Note) {
        guard let data = try? encoder.encode(note) else { return }
        try? data.write(to: fileURL(for: note.id), options: .atomic)
    }
}
