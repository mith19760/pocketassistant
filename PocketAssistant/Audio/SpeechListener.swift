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
/// A phrase ends after `silenceInterval` seconds without new words; it is then delivered
/// through `onUtterance` and a fresh recognition task starts immediately, so nothing is lost.
/// Recognition tasks are also restarted every ~50 s (Apple's limit is about one minute).
///
/// All public methods must be called on the main thread.
final class SpeechListener {
    var onPartial: (@MainActor (String) -> Void)?
    var onUtterance: (@MainActor (String) -> Void)?
    var onStatus: (@MainActor (String) -> Void)?

    var silenceInterval: TimeInterval = 0.9
    var localeID = "en-IN"

    /// When the user last produced new words (used for the latency read-out).
    private(set) var lastSpeechTime: Date?
    private(set) var isRunning = false
    private(set) var isSuspended = false

    private var engine = AVAudioEngine()
    private var recognizer: SFSpeechRecognizer?
    private let box = RecognitionRequestBox()
    private var task: SFSpeechRecognitionTask?
    private var generation = 0

    private var currentText = ""
    private var carryover = ""
    private var lastWordsAt = Date()
    private var taskStartedAt = Date()
    private var watchdog: Timer?
    private var configObserver: NSObjectProtocol?
    private var restartPending = false

    private static let maxTaskSeconds: TimeInterval = 50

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
        if recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        }
        box.set(request)

        generation += 1
        currentText = ""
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
            currentText = text
            lastWordsAt = Date()
            lastSpeechTime = lastWordsAt
            let shown = join(carryover, currentText)
            if let cb = onPartial { Task { @MainActor in cb(shown) } }
        }

        if isFinal || failed {
            // The task ended by itself. Keep the words as carry-over and start a new task;
            // the watchdog will deliver the phrase once the silence period has passed.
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

        if hasWords && now.timeIntervalSince(lastWordsAt) >= silenceInterval {
            emitUtterance(restart: true)
            return
        }
        if now.timeIntervalSince(taskStartedAt) >= Self.maxTaskSeconds {
            // Long phrase / long note: keep what we have and continue in a fresh task.
            carryover = join(carryover, currentText)
            currentText = ""
            startTask()
        }
    }

    private func emitUtterance(restart: Bool) {
        let phrase = join(carryover, currentText).trimmingCharacters(in: .whitespacesAndNewlines)
        carryover = ""
        currentText = ""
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
