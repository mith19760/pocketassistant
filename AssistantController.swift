import Foundation
import AVFoundation
import Speech
import UIKit
import Combine

enum OrbState: Equatable {
    case off
    case loading
    case listening
    case thinking
    case speaking
    case recording
    case paused

    var title: String {
        switch self {
        case .off: return "Off"
        case .loading: return "Loading offline AI…"
        case .listening: return "Listening"
        case .thinking: return "Thinking"
        case .speaking: return "Speaking"
        case .recording: return "Recording"
        case .paused: return "Paused — resuming soon"
        }
    }
}

/// The brain of the app: a small state machine that connects the microphone,
/// the AI engines, the voice, the beeps and the notes.
@MainActor
final class AssistantController: ObservableObject {
    // What the screen shows
    @Published private(set) var isOn = false
    @Published private(set) var state: OrbState = .off
    @Published private(set) var liveTranscript = ""
    @Published private(set) var conversation: [ChatMessage] = []
    @Published private(set) var isRecording = false
    @Published private(set) var recordingText = ""
    @Published private(set) var recordingStartedAt: Date?
    @Published private(set) var debugLine = ""
    @Published var alertMessage: String?

    let settings: AppSettings
    let notes: NotesStore
    let downloader: ModelDownloader
    let router: AIRouter

    private let listener = SpeechListener()
    private let speaker = Speaker()
    private let beeper = Beeper()
    private let audio = AudioSessionManager()

    private var cancellables = Set<AnyCancellable>()
    private var observers: [NSObjectProtocol] = []

    private var replyTask: Task<Void, Never>?
    private var replyStreamDone = true
    private var replyEngine: EngineKind?
    private var replyModelLabel = ""
    private var requestStartedAt: Date?
    private var waitingForFirstWord = false
    private var tickTimer: Timer?
    private var audioRestartScheduled = false

    private static let maxHistoryMessages = 32   // ≈ 16 question/answer turns

    init(settings: AppSettings, notes: NotesStore, downloader: ModelDownloader) {
        self.settings = settings
        self.notes = notes
        self.downloader = downloader
        self.router = AIRouter(settings: settings, downloader: downloader)
        wire()
    }

    var displayState: OrbState {
        router.isLoadingGemma ? .loading : state
    }

    // MARK: Wiring

    private func wire() {
        listener.silenceInterval = settings.silenceSeconds
        listener.localeID = settings.language

        listener.onPartial = { [weak self] text in self?.liveTranscript = text }
        listener.onUtterance = { [weak self] text in self?.handleUtterance(text) }
        listener.onPause = { [weak self] text in self?.handleRecordingPause(text) }
        updateRecognitionMode()
        listener.onStatus = { [weak self] text in self?.debugLine = text }

        speaker.onUtteranceStart = { [weak self] in self?.speechStarted() }
        speaker.onQueueEmpty = { [weak self] in self?.speakerIdle() }

        audio.onInterruptionBegan = { [weak self] in self?.interruptionBegan() }
        audio.onInterruptionEnded = { [weak self] in self?.scheduleAudioRestart(after: 0.6) }
        audio.onRouteChange = { [weak self] reason in self?.routeChanged(reason) }
        audio.onMediaServicesReset = { [weak self] in self?.scheduleAudioRestart(after: 1.0) }

        router.onConnectivityChange = { [weak self] online in self?.connectivityChanged(online) }

        // Forward router changes (loading state) to the UI.
        router.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)

        settings.$silenceSeconds
            .sink { [weak self] value in self?.listener.silenceInterval = value }
            .store(in: &cancellables)
        settings.$onlineSpeech
            .dropFirst()
            .sink { [weak self] value in self?.updateRecognitionMode(onlineSpeech: value) }
            .store(in: &cancellables)
        settings.$language
            .dropFirst()
            .sink { [weak self] lang in self?.languageChanged(lang) }
            .store(in: &cancellables)
        settings.$aiMode
            .dropFirst()
            .sink { [weak self] mode in self?.modeChanged(mode) }
            .store(in: &cancellables)

        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification,
                                            object: nil, queue: .main) { [weak self] _ in
            guard let strongSelf = self else { return }
            Task { @MainActor in strongSelf.memoryWarning() }
        })
        observers.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification,
                                            object: nil, queue: .main) { [weak self] _ in
            guard let strongSelf = self else { return }
            Task { @MainActor in strongSelf.enteredBackground() }
        })
        observers.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification,
                                            object: nil, queue: .main) { [weak self] _ in
            guard let strongSelf = self else { return }
            Task { @MainActor in strongSelf.becameActive() }
        })
    }

    // MARK: ON / OFF

    func setOn(_ on: Bool) {
        if on { turnOn() } else { turnOff() }
    }

    func turnOn() {
        guard !isOn else { return }
        Task {
            if let problem = await Self.requestPermissions() {
                alertMessage = problem
                return
            }
            isOn = true
            state = .listening
            do {
                try startAudio()
            } catch {
                state = .paused
                debugLine = "Audio start failed: \(error.localizedDescription)"
                scheduleAudioRestart(after: 2)
            }
            let problem = setupProblem
            say(problem == nil ? "Hi, I'm listening." : "Hi, I'm listening. \(problem!)")
            if let problem { conversation.append(ChatMessage(role: .info, text: problem)) }
            if problem == nil && settings.aiMode != .claude { preloadGemma(announceErrors: settings.aiMode == .local) }
        }
    }

    /// Why questions can't be answered right now in the chosen mode (nil = ready).
    /// Notes ("record" / "end") always work, even when this isn't nil.
    var setupProblem: String? {
        let needsGemma: Bool
        switch settings.aiMode {
        case .claude:
            return KeychainHelper.hasAPIKey ? nil : "Claude mode needs an API key. Switch to Local mode, or add a key in Settings. Notes still work."
        case .local:
            needsGemma = true
        case .auto:
            needsGemma = !(router.isOnline && KeychainHelper.hasAPIKey)
        }
        guard needsGemma else { return nil }
        if !GemmaEngine.isAvailableInThisBuild {
            return "The offline AI isn't in this version of the app yet, so I can only take notes. Install the Stage 2 build to ask questions."
        }
        if !downloader.isDownloaded {
            return "The offline AI isn't downloaded yet, so I can only take notes. Download it in Settings to ask questions."
        }
        return nil
    }

    func turnOff() {
        guard isOn else { return }
        if isRecording { finishRecording(announce: false) }
        isOn = false
        cancelReply()
        speaker.stop()
        listener.stop(commitPending: false)
        stopTick()
        audio.deactivate()
        router.unloadGemma()
        liveTranscript = ""
        state = .off
    }

    /// Apple's online speech recognition is more accurate; on-device is used when offline
    /// or when "Most accurate speech recognition" is turned off in Settings.
    /// (`onlineSpeech` is passed when the setting is changing, because the publisher
    /// fires before the new value is stored.)
    private func updateRecognitionMode(onlineSpeech: Bool? = nil, online: Bool? = nil) {
        let wantsOnline = onlineSpeech ?? settings.onlineSpeech
        let isOnline = online ?? router.isOnline
        listener.requireOnDevice = !(wantsOnline && isOnline)
    }

    private func startAudio() throws {
        updateRecognitionMode()
        try audio.activate()
        listener.localeID = settings.language
        listener.silenceInterval = settings.silenceSeconds
        try listener.restartEngine()
    }

    private static func requestPermissions() async -> String? {
        let micAllowed = await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            AVAudioApplication.requestRecordPermission { granted in cont.resume(returning: granted) }
        }
        if !micAllowed {
            return "Microphone access is off. Open the iPhone Settings app › Pocket Assistant and turn on Microphone."
        }
        let speechStatus = await withCheckedContinuation { (cont: CheckedContinuation<SFSpeechRecognizerAuthorizationStatus, Never>) in
            SFSpeechRecognizer.requestAuthorization { status in cont.resume(returning: status) }
        }
        if speechStatus != .authorized {
            return "Speech recognition is off. Open the iPhone Settings app › Pocket Assistant and turn on Speech Recognition."
        }
        return nil
    }

    // MARK: Hearing the user

    private func handleUtterance(_ text: String) {
        guard isOn else { return }
        liveTranscript = ""

        if isRecording {
            let stop = CommandParser.stopCommand(text)
            if stop.isCommand {
                appendToRecording(stop.remainder)
                finishRecording(announce: true)
            } else {
                appendToRecording(text)
            }
            return
        }

        guard state == .listening else { return }   // ignore while thinking/speaking
        let record = CommandParser.recordCommand(text)
        if record.isCommand {
            startRecording(initialText: record.remainder)
            return
        }
        ask(text, typed: false)
    }

    // MARK: Recording mode

    func toggleRecording() {
        if isRecording { finishRecording(announce: true) } else { startRecording(initialText: "") }
    }

    func startRecording(initialText: String) {
        guard isOn, !isRecording else { return }
        cancelReply()
        speaker.stop()
        listener.suspend()
        isRecording = true
        recordingText = initialText
        recordingStartedAt = Date()
        state = .recording
        // One recognition task across pauses: keeps sentence context, so notes are more accurate.
        listener.continuous = true
        beeper.single()
        after(0.35) { [weak self] in
            guard let self, self.isOn, self.isRecording else { return }
            self.listener.resume()
        }
    }

    /// Recording mode: the user paused. If their last words were "end" / "stop recording",
    /// save the note (without the command words).
    private func handleRecordingPause(_ pending: String) {
        guard isOn, isRecording, CommandParser.stopCommand(pending).isCommand else { return }
        // Re-check on everything heard so far, in case more words arrived in the meantime.
        let taken = listener.takePending()
        let stop = CommandParser.stopCommand(taken)
        if stop.isCommand {
            appendToRecording(stop.remainder)
            finishRecording(announce: true)
        } else {
            appendToRecording(taken)   // they kept talking: it wasn't the end
            liveTranscript = ""
        }
    }

    private func appendToRecording(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        recordingText = recordingText.isEmpty ? t : recordingText + " " + t
    }

    private func finishRecording(announce: Bool) {
        guard isRecording else { return }
        // Keep the words spoken since the last pause (End button, switching off).
        appendToRecording(listener.takePending())
        listener.continuous = false
        let text = recordingText.trimmingCharacters(in: .whitespacesAndNewlines)
        let duration = Date().timeIntervalSince(recordingStartedAt ?? Date())
        isRecording = false
        recordingText = ""
        recordingStartedAt = nil
        liveTranscript = ""

        let saved: Note? = text.isEmpty ? nil : notes.add(text: text, duration: duration)
        if let saved { generateTitle(for: saved) }

        guard announce, isOn else { return }
        listener.suspend()
        state = .speaking
        beeper.double()
        let message = saved == nil ? "The note was empty, so nothing was saved." : "Note saved"
        after(0.5) { [weak self] in
            self?.say(message)
        }
    }

    private func generateTitle(for note: Note) {
        guard let engine = router.titleEngine() else { return }
        let request = [ChatMessage(role: .user, text: Prompts.titleRequest(for: note.text))]
        let system = "You write very short, clear titles for personal voice notes."
        Task { [weak self] in
            var raw = ""
            let stream: AsyncThrowingStream<String, Error>
            if let claude = engine as? ClaudeEngine {
                stream = claude.streamReply(messages: request, system: system, webSearch: false)
            } else {
                stream = engine.streamReply(messages: request, system: system)
            }
            do {
                for try await piece in stream {
                    raw += piece
                    if raw.count > 200 { break }
                }
            } catch {
                return  // keep the fallback title (first words of the note)
            }
            if let title = SpeechText.cleanTitle(raw) {
                self?.notes.setTitle(title, for: note.id)
            }
        }
    }

    // MARK: Asking the AI

    /// Ask a question (spoken or typed).
    func ask(_ text: String, typed: Bool) {
        let question = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else { return }
        cancelReply()
        speaker.stop()

        let history = apiHistory() + [ChatMessage(role: .user, text: question)]
        conversation.append(ChatMessage(role: .user, text: question))
        trimConversation()

        listener.suspend()
        liveTranscript = ""
        state = .thinking
        requestStartedAt = typed ? Date() : (listener.lastSpeechTime ?? Date())
        waitingForFirstWord = true
        replyStreamDone = false
        startTick()

        replyTask = Task { [weak self] in
            await self?.runReply(history: history)
        }
    }

    private func apiHistory() -> [ChatMessage] {
        let usable = conversation.filter { $0.role != .info && !$0.text.isEmpty }
        return Array(usable.suffix(Self.maxHistoryMessages))
    }

    private func trimConversation() {
        if conversation.count > 80 { conversation.removeFirst(conversation.count - 80) }
    }

    private func runReply(history: [ChatMessage]) async {
        let resolved = await router.engineForReply()
        if Task.isCancelled { return }

        let engine: any AIEngine
        switch resolved {
        case .success(let e):
            engine = e
        case .failure(let error):
            showAndSpeakProblem(error)
            return
        }

        replyEngine = engine.kind
        replyModelLabel = engine.kind == .claude ? settings.claudeModel : downloader.variant.id
        let recentNotes = notes.recent(10)
        let system: String
        let messages: [ChatMessage]
        if engine.kind == .gemma {
            system = Prompts.gemmaSystem(notes: recentNotes, language: settings.language)
            // Gemma's context is ~4K tokens: keep about 8,000 characters of conversation.
            messages = Prompts.trimHistory(history, maxChars: 8_000)
        } else {
            system = Prompts.claudeSystem(notes: recentNotes, language: settings.language)
            messages = history
        }

        let reply = ChatMessage(role: .assistant, text: "", engine: engine.kind)
        let replyID = reply.id
        conversation.append(reply)

        var splitter = SentenceSplitter()
        do {
            for try await piece in engine.streamReply(messages: messages, system: system) {
                if Task.isCancelled { break }
                appendText(piece, to: replyID)
                for sentence in splitter.add(piece) { speakSentence(sentence) }
            }
            if !Task.isCancelled, let rest = splitter.flush() { speakSentence(rest) }
        } catch is CancellationError {
            // "Stop talking" or a new question.
        } catch {
            if Task.isCancelled { return }
            let problem = (error as? AIError) ?? AIError("Something went wrong: \(error.localizedDescription)")
            if let rest = splitter.flush() { speakSentence(rest) }
            appendText((textOf(replyID).isEmpty ? "" : "\n") + "⚠️ " + problem.spoken, to: replyID)
            if let detail = problem.detail { debugLine = "Error: \(detail.prefix(160))" }
            speakSentence(problem.spoken)
        }
        if Task.isCancelled { return }

        if textOf(replyID).isEmpty {
            conversation.removeAll { $0.id == replyID }
        }
        replyStreamDone = true
        stopTick()
        if !speaker.isBusy { finishSpeaking() }
    }

    private func appendText(_ text: String, to id: UUID) {
        guard let i = conversation.lastIndex(where: { $0.id == id }) else { return }
        conversation[i].text += text
    }

    private func textOf(_ id: UUID) -> String {
        conversation.last(where: { $0.id == id })?.text ?? ""
    }

    private func showAndSpeakProblem(_ error: AIError) {
        conversation.append(ChatMessage(role: .info, text: error.spoken))
        if let detail = error.detail { debugLine = "Error: \(detail.prefix(160))" }
        replyStreamDone = true
        stopTick()
        say(error.spoken)
    }

    // MARK: Speaking

    private func speakSentence(_ sentence: String) {
        let clean = SpeechText.clean(sentence)
        guard !clean.isEmpty else { return }
        if state != .speaking { state = .speaking }
        speaker.speak(clean, language: settings.language, rate: settings.speechRate)
    }

    /// Speak a short system sentence (greeting, "Note saved", errors).
    private func say(_ text: String) {
        listener.suspend()
        state = .speaking
        speaker.speak(text, language: settings.language, rate: settings.speechRate)
    }

    private func speechStarted() {
        guard waitingForFirstWord else { return }
        waitingForFirstWord = false
        stopTick()
        if let start = requestStartedAt, let engine = replyEngine {
            let seconds = Date().timeIntervalSince(start)
            debugLine = String(format: "%.1f s to first word · %@ (%@)", seconds, engine.label, replyModelLabel)
        }
    }

    private func speakerIdle() {
        if replyStreamDone { finishSpeaking() }
    }

    private func finishSpeaking() {
        guard !speaker.isBusy else { return }
        stopTick()
        waitingForFirstWord = false
        guard isOn else {
            state = .off
            return
        }
        guard state != .paused else { return }
        state = isRecording ? .recording : .listening
        // Small gap so the microphone doesn't catch the end of our own voice.
        after(0.25) { [weak self] in
            guard let self, self.isOn, !self.speaker.isBusy,
                  self.state == .listening || self.state == .recording else { return }
            self.listener.resume()
        }
    }

    /// "Stop talking" button.
    func stopTalking() {
        cancelReply()
        speaker.stop()
        finishSpeaking()
    }

    private func cancelReply() {
        replyTask?.cancel()
        replyTask = nil
        replyStreamDone = true
        stopTick()
    }

    // MARK: Thinking tick

    private func startTick() {
        stopTick()
        let timer = Timer(timeInterval: 2.0, repeats: true) { [weak self] _ in
            guard let strongSelf = self else { return }
            Task { @MainActor in strongSelf.tickFired() }
        }
        RunLoop.main.add(timer, forMode: .common)
        tickTimer = timer
    }

    private func tickFired() {
        guard waitingForFirstWord, state == .thinking else {
            stopTick()
            return
        }
        beeper.tick()
    }

    private func stopTick() {
        tickTimer?.invalidate()
        tickTimer = nil
    }

    // MARK: Interruptions, route changes, background

    private func interruptionBegan() {
        guard isOn else { return }
        cancelReply()
        speaker.stop()
        listener.stop(commitPending: true)
        state = .paused
    }

    private func scheduleAudioRestart(after seconds: Double) {
        guard isOn, !audioRestartScheduled else { return }
        audioRestartScheduled = true
        after(seconds) { [weak self] in
            guard let self else { return }
            self.audioRestartScheduled = false
            self.restartAudio()
        }
    }

    private func restartAudio() {
        guard isOn else { return }
        do {
            try startAudio()
            if state == .paused || state == .off { state = isRecording ? .recording : .listening }
            if state == .listening || state == .recording { listener.resume() }
            debugLine = "Resumed listening"
        } catch {
            state = .paused
            debugLine = "Waiting for the microphone… (\(error.localizedDescription))"
            scheduleAudioRestart(after: 2)
        }
    }

    private func routeChanged(_ reason: AVAudioSession.RouteChangeReason) {
        guard isOn, state != .paused else { return }
        if reason == .oldDeviceUnavailable && (state == .speaking || state == .thinking) {
            // Earphones were removed mid-answer: stop rather than talk out loud.
            stopTalking()
        }
        scheduleAudioRestart(after: 0.4)
    }

    private func becameActive() {
        downloader.refresh()
        if isOn && state == .paused { scheduleAudioRestart(after: 0.2) }
    }

    private func enteredBackground() {
        // iOS forbids GPU work in the background, so an offline answer can't continue.
        if replyEngine == .gemma && !replyStreamDone {
            cancelReply()
            speaker.stop()
            conversation.append(ChatMessage(role: .info, text: AIError.gemmaInBackground.spoken))
            say(AIError.gemmaInBackground.spoken)
        }
    }

    private func memoryWarning() {
        if replyEngine != .gemma || replyStreamDone {
            router.unloadGemma()
            debugLine = "Low memory: offline AI unloaded (it reloads when needed)"
        }
    }

    // MARK: Settings changes

    private func languageChanged(_ language: String) {
        listener.localeID = language
        guard isOn, state != .paused else { return }
        do { try listener.restartEngine() } catch { scheduleAudioRestart(after: 1) }
    }

    private func modeChanged(_ mode: AIMode) {
        guard isOn else { return }
        if mode == .claude {
            router.unloadGemma()
        } else {
            preloadGemma(announceErrors: mode == .local)
        }
    }

    private func preloadGemma(announceErrors: Bool) {
        guard GemmaEngine.isAvailableInThisBuild else {
            if announceErrors { conversation.append(ChatMessage(role: .info, text: AIError.gemmaComingSoon.spoken)) }
            return
        }
        guard downloader.isDownloaded else {
            if announceErrors { conversation.append(ChatMessage(role: .info, text: AIError.gemmaNotDownloaded.spoken)) }
            return
        }
        Task { [weak self] in
            guard let self else { return }
            if case .failure(let error) = await self.router.prepareGemma(), announceErrors {
                self.conversation.append(ChatMessage(role: .info, text: error.spoken))
                if self.state == .listening { self.say(error.spoken) }
            }
        }
    }

    private func connectivityChanged(_ online: Bool) {
        updateRecognitionMode(online: online)   // takes effect from the next recognition task
        // Without a key, Auto always uses the offline AI, so going on/offline changes nothing.
        guard isOn, settings.aiMode == .auto, KeychainHelper.hasAPIKey else { return }
        let text = online ? "Back online" : "Offline mode"
        conversation.append(ChatMessage(role: .info, text: text))
        if !online { preloadGemma(announceErrors: false) }
        if state == .listening { say(text) }
    }

    // MARK: Helpers

    private func after(_ seconds: Double, _ work: @escaping @MainActor () -> Void) {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            work()
        }
    }

    func clearConversation() {
        conversation.removeAll()
    }
}
