import Foundation
import Combine

/// User preferences, saved in UserDefaults so they survive app restarts.
/// (The Claude API key is NOT stored here — it lives in the Keychain.)
struct SettingChoice: Identifiable, Hashable {
    let id: String
    let label: String
}

final class AppSettings: ObservableObject {
    static let claudeModels: [SettingChoice] = [
        SettingChoice(id: "claude-haiku-5-5", label: "Haiku 5.5 (fastest)"),
        SettingChoice(id: "claude-sonnet-5-5", label: "Sonnet 5.5 (smarter)"),
        SettingChoice(id: "claude-opus-5-5", label: "Opus 5.5 (most capable)")
    ]

    static let languages: [SettingChoice] = [
        SettingChoice(id: "en-IN", label: "English (India)"),
        SettingChoice(id: "en-US", label: "English (US)"),
        SettingChoice(id: "en-GB", label: "English (UK)"),
        SettingChoice(id: "hi-IN", label: "Hindi"),
        SettingChoice(id: "ta-IN", label: "Tamil"),
        SettingChoice(id: "te-IN", label: "Telugu"),
        SettingChoice(id: "bn-IN", label: "Bengali"),
        SettingChoice(id: "mr-IN", label: "Marathi"),
        SettingChoice(id: "kn-IN", label: "Kannada")
    ]

    private let defaults = UserDefaults.standard

    @Published var aiMode: AIMode {
        didSet { defaults.set(aiMode.rawValue, forKey: "aiMode") }
    }
    @Published var claudeModel: String {
        didSet { defaults.set(claudeModel, forKey: "claudeModel") }
    }
    @Published var language: String {
        didSet { defaults.set(language, forKey: "language") }
    }
    /// 1.0 = normal speed. Range 0.5 ... 1.5.
    @Published var speechRate: Double {
        didSet { defaults.set(speechRate, forKey: "speechRate") }
    }
    /// Seconds of silence that end a phrase. Range 0.5 ... 3.0.
    @Published var silenceSeconds: Double {
        didSet { defaults.set(silenceSeconds, forKey: "silenceSeconds") }
    }
    /// Use Apple's online speech recognition when connected (more accurate than on-device).
    @Published var onlineSpeech: Bool {
        didSet { defaults.set(onlineSpeech, forKey: "onlineSpeech") }
    }
    /// Hugging Face id of the offline model to use.
    @Published var gemmaModelID: String {
        didSet { defaults.set(gemmaModelID, forKey: "gemmaModelID") }
    }

    init() {
        aiMode = AIMode(rawValue: defaults.string(forKey: "aiMode") ?? "") ?? .local
        claudeModel = defaults.string(forKey: "claudeModel") ?? "claude-haiku-5-5"
        language = defaults.string(forKey: "language") ?? "en-IN"
        let rate = defaults.double(forKey: "speechRate")
        speechRate = rate == 0 ? 1.0 : rate
        let silence = defaults.double(forKey: "silenceSeconds")
        silenceSeconds = silence == 0 ? 0.9 : silence
        onlineSpeech = defaults.object(forKey: "onlineSpeech") as? Bool ?? true
        gemmaModelID = defaults.string(forKey: "gemmaModelID") ?? GemmaCatalog.standard.id
    }
}
