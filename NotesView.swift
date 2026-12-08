import SwiftUI
import UIKit

struct NotesListView: View {
    @EnvironmentObject private var notes: NotesStore
    @State private var search = ""

    private var filtered: [Note] {
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return notes.notes }
        return notes.notes.filter {
            $0.title.localizedCaseInsensitiveContains(q) || $0.text.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if notes.notes.isEmpty {
                    ContentUnavailableView("No notes yet",
                                           systemImage: "note.text",
                                           description: Text("Turn the AI on and say \"record\". Say \"end\" when you're done."))
                } else {
                    List {
                        ForEach(filtered) { note in
                            NavigationLink(value: note.id) {
                                NoteRow(note: note)
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                }
            }
            .navigationTitle("Notes")
            .searchable(text: $search, prompt: "Search notes")
            .navigationDestination(for: UUID.self) { id in
                NoteDetailView(noteID: id)
            }
            .refreshable { notes.load() }
        }
    }
}

struct NoteRow: View {
    let note: Note

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(note.title)
                .font(.headline)
                .lineLimit(1)
            Text(note.text)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            HStack {
                Text(note.date, style: .date)
                Text(note.date, style: .time)
                Spacer()
                Label(SpeechText.duration(note.duration), systemImage: "timer")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }
}

struct NoteDetailView: View {
    let noteID: UUID
    @EnvironmentObject private var notes: NotesStore
    @Environment(\.dismiss) private var dismiss

    @State private var editing = false
    @State private var draftTitle = ""
    @State private var draftText = ""
    @State private var confirmDelete = false
    @State private var copied = false

    private var note: Note? { notes.notes.first { $0.id == noteID } }

    var body: some View {
        Group {
            if let note {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if editing {
                            TextField("Title", text: $draftTitle)
                                .font(.title2.weight(.semibold))
                                .textFieldStyle(.roundedBorder)
                            TextEditor(text: $draftText)
                                .frame(minHeight: 300)
                                .padding(6)
                                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.3)))
                        } else {
                            Text(note.title)
                                .font(.title2.weight(.semibold))
                            HStack(spacing: 12) {
                                Label { Text(note.date, format: .dateTime.day().month().year().hour().minute()) }
                                      icon: { Image(systemName: "calendar") }
                                Label(SpeechText.duration(note.duration), systemImage: "timer")
                            }
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            Text(note.text)
                                .font(.body)
                                .textSelection(.enabled)
                        }
                    }
                    .padding()
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .toolbar { toolbar(for: note) }
                .confirmationDialog("Delete this note?", isPresented: $confirmDelete, titleVisibility: .visible) {
                    Button("Delete", role: .destructive) {
                        notes.delete(note)
                        dismiss()
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("This can't be undone.")
                }
            } else {
                ContentUnavailableView("Note not found", systemImage: "questionmark.folder")
            }
        }
        .navigationBarTitleDisplayMode(.inline)
    }

    @ToolbarContentBuilder
    private func toolbar(for note: Note) -> some ToolbarContent {
        if editing {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { editing = false }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    var updated = note
                    updated.title = draftTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? note.title : draftTitle
                    updated.text = draftText
                    notes.update(updated)
                    editing = false
                }
            }
        } else {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    UIPasteboard.general.string = note.text
                    copied = true
                } label: {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                }
                .accessibilityLabel("Copy")

                ShareLink(item: "\(note.title)\n\n\(note.text)") {
                    Image(systemName: "square.and.arrow.up")
                }
                .accessibilityLabel("Share")

                Button {
                    draftTitle = note.title
                    draftText = note.text
                    editing = true
                } label: {
                    Image(systemName: "pencil")
                }
                .accessibilityLabel("Edit")

                Button(role: .destructive) {
                    confirmDelete = true
                } label: {
                    Image(systemName: "trash")
                }
                .accessibilityLabel("Delete")
            }
        }
    }
}
