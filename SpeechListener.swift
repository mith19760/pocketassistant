import Foundation
import AVFoundation
import Speech

/// Thread-safe holder for the current recognition request. The microphone tap runs on
/// an audio thread, so it must not touch main-thread objects directly.
final class RecognitionRequestBox: @unchecked Sendable {
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?

    func set(_ newRequest: SFSpeechAudioBufferRecognitionRequest?) {
        lock.lock(); let old = request; request = newRequest; lock.unlock()
        if old !== newRequest { old?.endAudio() }
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        lock.lock(); let current = request; lock.unlock()
        current?.append(buffer)
    }
}

enum ListenerError: LocalizedError {
    case noMicrophone
    case recognizerUnavailable

    var errorDescription: String? {
        switch self {
        case .noMicrophone: return "No microphone is available right now."
        case .recognizerUnavailable: return "Speech recognition isn't available for this language."
        }
    }
}

/// Continuously listens with AVAudioEngine + SFSpeechRecognizer.
///
/// Two ways of working:
/// - **Phrase mode** (assistant): a phrase ends after `silenceInterval` seconds without new words.
///   It is delivered through `onUtterance`, and a fresh recognition task starts immediately.
/// - **Continuous mode** (`continuous = true`, used while recording a note): ONE recognition task
///   keeps running across pauses, so the recogniser keeps the context of whole sentences (much more
///   accurate). Pauses are only reported through `onPause` (so "end" can be detected); text is
///   committed through `onUtterance` at a pause once the task is older than ~25 s, or at Apple's
///   ~1-minute task limit.
///
/// All public methods must be called on the main thread.
final class SpeechListener {
    var onPartial: (@MainActor (String) -> Void)?
    var onUtterance: (@MainActor (String) -> Void)?
    /// Continuous mode only: called once per pause with the text not yet committed.
    var onPause: (@MainActor (String) -> Void)?
    var onStatus: (@MainActor (String) -> Void)?

    var silenceInterval: TimeInterval = 0.9
    var localeID = "en-IN"
    /// true = keep audio on the phone (Apple's on-device recogniser, less accurate).
    /// false = Apple's online recogniser when available (more accurate). Applies from the next task.
    var requireOnDevice = false
    /// Recording-a-note mode (see class comment). Call `takePending()` before switching it off.
    var continuous = false

    /// When the user last produced new words (used for the latency read-out).
    private(set) var lastSpeechTime: Date?
    private(set) var isRunning = false
    private(set) var isSuspended = false

    private var engine = AVAudioEngine()
    private var recognizer: SFSpeechRecognizer?
    private let box = RecognitionRequestBox()
    private var task: SFSpeechRecognitionTask?
    private var generation = 0

    /// Text of the current task.
    private var currentText = ""
    /// Text from earlier tasks (or earlier recogniser segments) not yet delivered.
    private var carryover = ""
    private var lastWordsAt = Date()
    private var taskStartedAt = Date()
    private var pauseReported = false
    private var watchdog: Timer?
    private var configObserver: NSObjectProtocol?
    private var restartPending = false

    /// Apple stops a recognition task after about a minute.
    private static let maxTaskSeconds: TimeInterval = 55
    /// In continuous mode, commit text at the first pause after this many seconds.
    private static let commitAfterSeconds: TimeInterval = 25

    private static let commandHints = ["record", "start recording", "take a note", "end", "end recording", "stop recording"]

    // MARK: Engine

    func start() throws {
        if isRunning { return }
        recognizer = SFSpeechRecognizer(locale: Locale(identifier: localeID)) ?? SFSpeechRecognizer()
        guard recognizer != nil else { throw ListenerError.recognizerUnavailable }

        engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw ListenerError.noMicrophone }

        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format, block: Self.makeTapBlock(box))
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw error
        }
        isRunning = true

        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            self?.engineConfigurationChanged()
        }

        if !isSuspended { startTask() }
        startWatchdog()
    }

    /// Stops the microphone. If `commitPending` is true, words heard so far are delivered first.
    func stop(commitPending: Bool) {
        if commitPending { emitUtterance(restart: false) }
        watchdog?.invalidate()
        watchdog = nil
        cancelTask()
        if let configObserver { NotificationCenter.default.removeObserver(configObserver) }
        configObserver = nil
        if isRunning {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        isRunning = false
        currentText = ""
        carryover = ""
    }

    /// Re-creates the audio engine (after interruptions or when earphones change).
    func restartEngine() throws {
        stop(commitPending: true)
        try start()
    }

    /// Returns all words heard but not yet delivered, clears them and starts a fresh task.
    /// Used when "end" is detected or the End button is tapped, so the last words are never lost.
    func takePending() -> String {
        let pending = join(carryover, currentText).trimmingCharacters(in: .whitespacesAndNewlines)
        carryover = ""
        currentText = ""
        pauseReported = false
        if isRunning && !isSuspended { startTask() }
        return pending
    }

    /// Temporarily ignore the microphone (while the assistant speaks, so it doesn't hear itself).
    func suspend() {
        guard !isSuspended else { return }
        isSuspended = true
        cancelTask()
        currentText = ""
        carryover = ""
    }

    func resume() {
        guard isSuspended else { return }
        isSuspended = false
        if isRunning {
            startTask()
        } else {
            try? start()
        }
    }

    // MARK: Recognition tasks

    private static func makeTapBlock(_ box: RecognitionRequestBox) -> AVAudioNodeTapBlock {
        return { buffer, _ in box.append(buffer) }
    }

    private static func makeResultHandler(listener: SpeechListener, generation: Int)
        -> (SFSpeechRecognitionResult?, Error?) -> Void {
        return { [weak listener] result, error in
            let text = result?.bestTranscription.formattedString
            let isFinal = result?.isFinal ?? false
            let failed = error != nil
            guard let strongListener = listener else { return }
            DispatchQueue.main.async {
                strongListener.handleResult(generation: generation, text: text, isFinal: isFinal, failed: failed)
            }
        }
    }

    private func startTask() {
        cancelTask()
        guard isRunning, !isSuspended, let recognizer else { return }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.taskHint = .dictation
        request.addsPunctuation = true
        request.contextualStrings = Self.commandHints
        // Online recognition is noticeably more accurate. The controller asks for on-device
        // only when offline or when the user turned online recognition off.
        request.requiresOnDeviceRecognition = requireOnDevice && recognizer.supportsOnDeviceRecognition
        box.set(request)

        generation += 1
        currentText = ""
        pauseReported = false
        taskStartedAt = Date()
        task = recognizer.recognitionTask(with: request,
                                          resultHandler: Self.makeResultHandler(listener: self, generation: generation))
    }

    private func cancelTask() {
        generation += 1          // ignore any late callbacks from the old task
        task?.cancel()
        task = nil
        box.set(nil)
    }

    private func handleResult(generation: Int, text: String?, isFinal: Bool, failed: Bool) {
        guard generation == self.generation, isRunning, !isSuspended else { return }

        if let text, !text.isEmpty, text != currentText {
            // Recent iOS versions sometimes start the transcript over after a pause. Keep the
            // earlier words instead of losing them.
            if Self.looksLikeRestart(old: currentText, new: text) {
                carryover = join(carryover, currentText)
            }
            currentText = text
            lastWordsAt = Date()
            lastSpeechTime = lastWordsAt
            pauseReported = false
            let shown = join(carryover, currentText)
            if let cb = onPartial { Task { @MainActor in cb(shown) } }
        }

        if isFinal || failed {
            // The task ended by itself. Keep the words and start a new task; they are delivered
            // at the next pause.
            carryover = join(carryover, currentText)
            currentText = ""
            if failed && carryover.isEmpty {
                // e.g. "no speech detected" — restart a little later to avoid a busy loop.
                scheduleTaskRestart(after: 0.5)
            } else {
                startTask()
            }
        }
    }

    /// True when the recogniser has dropped what it said before (a new, much shorter
    /// transcript that starts differently), rather than just correcting a word.
    private static func looksLikeRestart(old: String, new: String) -> Bool {
        let oldWords = old.split(separator: " ")
        let newWords = new.split(separator: " ")
        guard oldWords.count >= 3, newWords.count < oldWords.count else { return false }
        guard new.count * 2 < old.count else { return false }
        let firstOld = oldWords.first.map { $0.lowercased() } ?? ""
        let firstNew = newWords.first.map { $0.lowercased() } ?? ""
        return firstOld != firstNew
    }

    private func scheduleTaskRestart(after seconds: TimeInterval) {
        guard !restartPending else { return }
        restartPending = true
        cancelTask()
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self else { return }
            self.restartPending = false
            if self.isRunning && !self.isSuspended && self.task == nil { self.startTask() }
        }
    }

    // MARK: Silence detection

    private func startWatchdog() {
        watchdog?.invalidate()
        let timer = Timer(timeInterval: 0.15, repeats: true) { [weak self] _ in
            self?.watchdogTick()
        }
        RunLoop.main.add(timer, forMode: .common)
        watchdog = timer
    }

    private func watchdogTick() {
        guard isRunning, !isSuspended else { return }
        let now = Date()
        let hasWords = !currentText.isEmpty || !carryover.isEmpty
        let silent = now.timeIntervalSince(lastWordsAt) >= silenceInterval
        let taskAge = now.timeIntervalSince(taskStartedAt)

        if continuous {
            if hasWords && silent {
                if taskAge >= Self.commitAfterSeconds {
                    emitUtterance(restart: true)      // natural pause: safe moment to start a new task
                } else if !pauseReported {
                    pauseReported = true
                    let pending = join(carryover, currentText)
                    if let cb = onPause { Task { @MainActor in cb(pending) } }
                }
                return
            }
            if taskAge >= Self.maxTaskSeconds {
                // No pause for almost a minute: keep the words and continue in a fresh task.
                carryover = join(carryover, currentText)
                currentText = ""
                startTask()
            }
            return
        }

        if hasWords && silent {
            emitUtterance(restart: true)
            return
        }
        if taskAge >= Self.maxTaskSeconds {
            carryover = join(carryover, currentText)
            currentText = ""
            startTask()
        }
    }

    private func emitUtterance(restart: Bool) {
        let phrase = join(carryover, currentText).trimmingCharacters(in: .whitespacesAndNewlines)
        carryover = ""
        currentText = ""
        pauseReported = false
        if restart { startTask() }
        guard !phrase.isEmpty, let cb = onUtterance else { return }
        Task { @MainActor in cb(phrase) }
    }

    private func engineConfigurationChanged() {
        guard isRunning else { return }
        // Route/format changed (earphones in or out). Rebuild the engine shortly.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self, self.isRunning, !self.engine.isRunning else { return }
            do {
                try self.restartEngine()
            } catch {
                if let cb = self.onStatus { Task { @MainActor in cb("Microphone restart failed: \(error.localizedDescription)") } }
            }
        }
    }

    private func join(_ a: String, _ b: String) -> String {
        if a.isEmpty { return b }
        if b.isEmpty { return a }
        return a + " " + b
    }
}
