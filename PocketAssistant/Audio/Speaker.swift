import Foundation
import AVFoundation

/// Speaks text sentence by sentence with AVSpeechSynthesizer.
/// Sentences are queued, so speech starts as soon as the first sentence is ready.
/// All public methods must be called on the main thread.
final class Speaker: NSObject, AVSpeechSynthesizerDelegate {
    /// Called when any utterance starts being spoken.
    var onUtteranceStart: (@MainActor () -> Void)?
    /// Called when everything queued has been spoken (or speech was stopped).
    var onQueueEmpty: (@MainActor () -> Void)?

    private let synthesizer = AVSpeechSynthesizer()
    private var active = Set<ObjectIdentifier>()
    private var voiceCache: [String: AVSpeechSynthesisVoice] = [:]

    var isBusy: Bool { !active.isEmpty }

    override init() {
        super.init()
        synthesizer.delegate = self
        synthesizer.usesApplicationAudioSession = true
    }

    func speak(_ text: String, language: String, rate: Double) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let utterance = AVSpeechUtterance(string: trimmed)
        utterance.voice = voice(for: language)
        let base = Double(AVSpeechUtteranceDefaultSpeechRate)
        let wanted = base * rate
        let clamped = min(max(wanted, Double(AVSpeechUtteranceMinimumSpeechRate)), Double(AVSpeechUtteranceMaximumSpeechRate))
        utterance.rate = Float(clamped)
        utterance.postUtteranceDelay = 0.03
        active.insert(ObjectIdentifier(utterance))
        synthesizer.speak(utterance)
    }

    /// "Stop talking": cut everything immediately.
    func stop() {
        let wasBusy = isBusy
        active.removeAll()
        synthesizer.stopSpeaking(at: .immediate)
        if wasBusy, let cb = onQueueEmpty { Task { @MainActor in cb() } }
    }

    /// Picks the best installed voice for the language (enhanced/premium if downloaded).
    private func voice(for language: String) -> AVSpeechSynthesisVoice? {
        if let cached = voiceCache[language] { return cached }
        let candidates = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == language }
        let best = candidates.max { $0.quality.rawValue < $1.quality.rawValue }
            ?? AVSpeechSynthesisVoice(language: language)
            ?? AVSpeechSynthesisVoice(language: String(language.prefix(2)))
        if let best { voiceCache[language] = best }
        return best
    }

    private func finished(_ utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        guard active.contains(id) else { return }   // stale callback after stop()
        active.remove(id)
        if active.isEmpty, let cb = onQueueEmpty { Task { @MainActor in cb() } }
    }

    // MARK: AVSpeechSynthesizerDelegate (may be called off the main thread)

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.active.contains(ObjectIdentifier(utterance)), let cb = self.onUtteranceStart else { return }
            Task { @MainActor in cb() }
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        DispatchQueue.main.async { [weak self] in self?.finished(utterance) }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        DispatchQueue.main.async { [weak self] in self?.finished(utterance) }
    }
}
