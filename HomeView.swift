import SwiftUI

struct HomeView: View {
    @EnvironmentObject private var controller: AssistantController
    @EnvironmentObject private var settings: AppSettings
    // Observed so the "not ready" hint disappears as soon as the download finishes.
    @EnvironmentObject private var downloader: ModelDownloader
    @State private var typed = ""
    @FocusState private var typing: Bool

    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                powerSwitch
                modePicker
                if let problem = controller.setupProblem {
                    Label(problem, systemImage: "info.circle")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: 12).fill(Color.orange.opacity(0.12)))
                }
                OrbView(state: controller.displayState, recordingStartedAt: controller.recordingStartedAt)
                    .padding(.top, 4)
                liveText
                actionButtons
                if !controller.debugLine.isEmpty {
                    Text(controller.debugLine)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                conversationList
                inputBar
            }
            .padding(.horizontal)
            .padding(.bottom, 8)
            .navigationTitle("Pocket Assistant")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        controller.clearConversation()
                    } label: {
                        Image(systemName: "trash")
                    }
                    .accessibilityLabel("Clear conversation")
                    .disabled(controller.conversation.isEmpty)
                }
            }
        }
    }

    // MARK: Pieces

    private var powerSwitch: some View {
        Button {
            controller.setOn(!controller.isOn)
        } label: {
            HStack(spacing: 14) {
                Image(systemName: "power")
                    .font(.title2.weight(.bold))
                Text(controller.isOn ? "AI is ON" : "AI is OFF")
                    .font(.title3.weight(.semibold))
                Spacer()
                Capsule()
                    .fill(controller.isOn ? Color.green : Color.gray.opacity(0.4))
                    .frame(width: 64, height: 36)
                    .overlay(alignment: controller.isOn ? .trailing : .leading) {
                        Circle().fill(.white).padding(3).shadow(radius: 1)
                    }
                    .animation(.spring(duration: 0.25), value: controller.isOn)
            }
            .padding(.horizontal, 18)
            .frame(maxWidth: .infinity, minHeight: 64)
            .background(RoundedRectangle(cornerRadius: 18).fill(Color(.secondarySystemBackground)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(controller.isOn ? "Turn the AI off" : "Turn the AI on")
    }

    private var modePicker: some View {
        Picker("AI", selection: $settings.aiMode) {
            ForEach(AIMode.allCases) { mode in
                Text(mode.label).tag(mode)
            }
        }
        .pickerStyle(.segmented)
        .controlSize(.large)
    }

    @ViewBuilder
    private var liveText: some View {
        if controller.isRecording {
            ScrollView {
                Text(recordingPreview)
                    .font(.body)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 110)
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color.red.opacity(0.08)))
        } else if !controller.liveTranscript.isEmpty {
            Text(controller.liveTranscript)
                .font(.body.italic())
                .foregroundStyle(.secondary)
                .lineLimit(3)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var recordingPreview: String {
        let parts = [controller.recordingText, controller.liveTranscript].filter { !$0.isEmpty }
        return parts.isEmpty ? "Speak now… say \"end\" to finish." : parts.joined(separator: " ")
    }

    private var actionButtons: some View {
        HStack(spacing: 12) {
            Button {
                controller.stopTalking()
            } label: {
                Label("Stop talking", systemImage: "stop.fill")
                    .frame(maxWidth: .infinity, minHeight: 48)
            }
            .buttonStyle(.bordered)
            .tint(.orange)
            .disabled(!(controller.state == .speaking || controller.state == .thinking))

            Button {
                controller.toggleRecording()
            } label: {
                Label(controller.isRecording ? "End" : "Record",
                      systemImage: controller.isRecording ? "stop.circle.fill" : "record.circle")
                    .frame(maxWidth: .infinity, minHeight: 48)
            }
            .buttonStyle(.borderedProminent)
            .tint(controller.isRecording ? .red : .accentColor)
            .disabled(!controller.isOn)
        }
        .font(.headline)
    }

    private var conversationList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 10) {
                    if controller.conversation.isEmpty {
                        Text("Turn the AI on and ask anything.\nSay \"record\" to take a note, \"end\" to save it.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.top, 20)
                    }
                    ForEach(controller.conversation) { message in
                        MessageBubble(message: message)
                            .id(message.id)
                    }
                }
                .padding(.vertical, 4)
            }
            .onChange(of: controller.conversation.last?.text) {
                if let id = controller.conversation.last?.id {
                    withAnimation { proxy.scrollTo(id, anchor: .bottom) }
                }
            }
        }
    }

    private var inputBar: some View {
        HStack(spacing: 8) {
            TextField("Type a question…", text: $typed)
                .textFieldStyle(.roundedBorder)
                .focused($typing)
                .submitLabel(.send)
                .onSubmit(send)
            Button(action: send) {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 34))
            }
            .disabled(typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityLabel("Send")
        }
    }

    private func send() {
        let text = typed
        typed = ""
        typing = false
        controller.ask(text, typed: true)
    }
}

struct MessageBubble: View {
    let message: ChatMessage

    var body: some View {
        switch message.role {
        case .info:
            Text(message.text)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
        case .user:
            HStack {
                Spacer(minLength: 40)
                Text(message.text)
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 16).fill(Color.accentColor.opacity(0.18)))
            }
        case .assistant:
            HStack {
                VStack(alignment: .leading, spacing: 6) {
                    if let engine = message.engine {
                        Text(engine.label)
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(engine == .claude ? Color.orange.opacity(0.25) : Color.blue.opacity(0.25)))
                    }
                    Text(message.text.isEmpty ? "…" : message.text)
                        .textSelection(.enabled)
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 16).fill(Color(.secondarySystemBackground)))
                Spacer(minLength: 40)
            }
        }
    }
}
