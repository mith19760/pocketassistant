import SwiftUI

@main
@MainActor
struct PocketAssistantApp: App {
    @StateObject private var settings: AppSettings
    @StateObject private var notes: NotesStore
    @StateObject private var downloader: ModelDownloader
    @StateObject private var controller: AssistantController

    init() {
        let settings = AppSettings()
        let notes = NotesStore()
        let downloader = ModelDownloader(settings: settings)
        let controller = AssistantController(settings: settings, notes: notes, downloader: downloader)
        _settings = StateObject(wrappedValue: settings)
        _notes = StateObject(wrappedValue: notes)
        _downloader = StateObject(wrappedValue: downloader)
        _controller = StateObject(wrappedValue: controller)
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(settings)
                .environmentObject(notes)
                .environmentObject(downloader)
                .environmentObject(controller)
        }
    }
}

struct ContentView: View {
    @EnvironmentObject private var controller: AssistantController

    var body: some View {
        TabView {
            HomeView()
                .tabItem { Label("Assistant", systemImage: "waveform.circle") }
            NotesListView()
                .tabItem { Label("Notes", systemImage: "note.text") }
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape") }
        }
        .alert("Pocket Assistant",
               isPresented: Binding(get: { controller.alertMessage != nil },
                                    set: { if !$0 { controller.alertMessage = nil } })) {
            Button("OK", role: .cancel) { controller.alertMessage = nil }
        } message: {
            Text(controller.alertMessage ?? "")
        }
    }
}
