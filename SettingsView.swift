import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var downloader: ModelDownloader
    @EnvironmentObject private var controller: AssistantController

    @State private var keyDraft = ""
    @State private var hasKey = KeychainHelper.hasAPIKey
    @State private var keyMessage = ""
    @State private var confirmDeleteModel = false

    var body: some View {
        NavigationStack {
            Form {
                aiSection
                gemmaSection
                claudeSection
                voiceSection
                helpSection
            }
            .navigationTitle("Settings")
        }
    }

    // MARK: Sections

    private var aiSection: some View {
        Section {
            Picker("AI mode", selection: $settings.aiMode) {
                ForEach(AIMode.allCases) { mode in
                    Text(mode.label).tag(mode)
                }
            }
            .pickerStyle(.segmented)
        } header: {
            Text("Which AI answers")
        } footer: {
            Text("Local (default): the offline Gemma model on your phone — no account or key needed. Claude: online, needs an API key. Auto: Claude when you're online and a key is saved, Gemma otherwise.")
        }
    }

    private var claudeSection: some View {
        Section {
            HStack {
                Image(systemName: hasKey ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(hasKey ? .green : .orange)
                Text(hasKey ? "API key saved" : "No API key (optional)")
            }
            SecureField("Paste your Claude API key (sk-ant-…)", text: $keyDraft)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            HStack {
                Button("Save key") {
                    if KeychainHelper.saveAPIKey(keyDraft) {
                        keyDraft = ""
                        keyMessage = "Saved securely in the Keychain."
                    } else {
                        keyMessage = "Couldn't save that key."
                    }
                    hasKey = KeychainHelper.hasAPIKey
                }
                .disabled(keyDraft.trimmingCharacters(in: .whitespaces).isEmpty)
                Spacer()
                if hasKey {
                    Button("Remove key", role: .destructive) {
                        KeychainHelper.deleteAPIKey()
                        hasKey = false
                        keyMessage = "Key removed."
                    }
                }
            }
            .buttonStyle(.borderless)
            if !keyMessage.isEmpty {
                Text(keyMessage).font(.footnote).foregroundStyle(.secondary)
            }
            Picker("Claude model", selection: $settings.claudeModel) {
                ForEach(AppSettings.claudeModels) { model in
                    Text(model.label).tag(model.id)
                }
            }
        } header: {
            Text("Claude (optional, online)")
        } footer: {
            Text("Not needed to use the app. If you add a key later (console.anthropic.com › API Keys), choose Claude or Auto mode for answers with up-to-date web search. Haiku answers fastest.")
        }
    }

    @ViewBuilder
    private var gemmaSection: some View {
        Section {
            if !GemmaEngine.isAvailableInThisBuild {
                Label("Coming soon: this build doesn't include the offline AI yet (Stage 1). Build Stage 2 to add it.",
                      systemImage: "hourglass")
                    .font(.callout)
            } else {
                Picker("Model", selection: $settings.gemmaModelID) {
                    ForEach(GemmaCatalog.all) { variant in
                        Text(variant.title).tag(variant.id)
                    }
                }
                .disabled(downloader.status == .downloading)
                Text("\(downloader.variant.approxSize) download. \(downloader.variant.note)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                switch downloader.status {
                case .notDownloaded:
                    Button {
                        downloader.start()
                    } label: {
                        Label("Download offline AI (Gemma) — \(downloader.variant.approxSize)", systemImage: "arrow.down.circle")
                    }
                    Text("Use Wi-Fi: this is a large download. Keep the app open until it finishes.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                case .downloading:
                    VStack(alignment: .leading, spacing: 6) {
                        ProgressView(value: downloader.progress)
                        Text(progressText)
                            .font(.footnote.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Button("Cancel download", role: .destructive) { downloader.cancel() }
                case .downloaded:
                    Label("Downloaded and ready", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Button("Delete offline AI", role: .destructive) { confirmDeleteModel = true }
                case .failed(let message):
                    Text(message).foregroundStyle(.red).font(.callout)
                    Button("Try again") { downloader.start() }
                }
            }
        } header: {
            Text("Offline AI (Gemma 4, on-device)")
        } footer: {
            Text("Runs without internet. Works best on iPhone 15 Pro or newer. It can't run while the screen is locked — iOS doesn't allow it.")
        }
        .confirmationDialog("Delete the offline AI?", isPresented: $confirmDeleteModel, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                controller.router.unloadGemma()
                downloader.delete()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This frees \(downloader.variant.approxSize). You can download it again later.")
        }
    }

    private var progressText: String {
        let done = Double(downloader.bytesDone) / 1_000_000_000
        let total = Double(downloader.bytesTotal) / 1_000_000_000
        if downloader.bytesTotal == 0 { return "Starting…" }
        return String(format: "%.2f of %.2f GB (%.0f%%)", done, total, downloader.progress * 100)
    }

    private var voiceSection: some View {
        Section {
            Picker("Language", selection: $settings.language) {
                ForEach(AppSettings.languages) { lang in
                    Text(lang.label).tag(lang.id)
                }
            }
            Toggle("Most accurate speech recognition", isOn: $settings.onlineSpeech)
            VStack(alignment: .leading) {
                Text("Speaking speed: \(String(format: "%.1f×", settings.speechRate))")
                Slider(value: $settings.speechRate, in: 0.5...1.5, step: 0.1)
            }
            VStack(alignment: .leading) {
                Text("Pause before answering: \(String(format: "%.1f s", settings.silenceSeconds))")
                Slider(value: $settings.silenceSeconds, in: 0.5...3.0, step: 0.1)
            }
        } header: {
            Text("Voice")
        } footer: {
            Text("Most accurate speech recognition: when you're online, your voice is turned into text by Apple's servers, which is much more accurate. Turn it off to keep audio on the phone (less accurate). Offline, the phone's own recogniser is always used.\nThe pause is how long you must be silent before it treats your sentence as finished. Make it longer if it cuts you off.")
        }
    }

    private var helpSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                helpRow("“record”, “start recording”, “record this”, “take a note”", "Start a voice note (one beep).")
                helpRow("“end”, “end recording”, “stop recording”", "Save the note (two beeps). Say it as the last words, then pause.")
                helpRow("Anything else", "Sent to the AI; the answer is spoken in your earphones.")
                helpRow("Turning off", "Only the big switch turns the AI off. It keeps listening with the screen locked.")
            }
            .padding(.vertical, 4)
        } header: {
            Text("Voice commands")
        }
    }

    private func helpRow(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.subheadline.weight(.semibold))
            Text(detail).font(.footnote).foregroundStyle(.secondary)
        }
    }
}
