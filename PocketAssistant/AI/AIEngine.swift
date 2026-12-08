import Foundation

/// Which AI answered.
enum EngineKind: String, Codable {
    case claude
    case gemma

    var label: String {
        switch self {
        case .claude: return "Claude"
        case .gemma: return "Gemma"
        }
    }
}

/// The Claude | Local | Auto switch.
enum AIMode: String, CaseIterable, Identifiable, Codable {
    case claude
    case local
    case auto

    var id: String { rawValue }

    var label: String {
        switch self {
        case .claude: return "Claude"
        case .local: return "Local"
        case .auto: return "Auto"
        }
    }
}

struct ChatMessage: Identifiable, Equatable {
    enum Role: String {
        case user
        case assistant
        /// Information bubble shown in the app only (never sent to an AI).
        case info
    }

    let id: UUID
    var role: Role
    var text: String
    var engine: EngineKind?
    var date: Date

    init(role: Role, text: String, engine: EngineKind? = nil) {
        self.id = UUID()
        self.role = role
        self.text = text
        self.engine = engine
        self.date = Date()
    }
}

/// An error with a sentence that can be spoken to the user.
struct AIError: LocalizedError {
    let spoken: String
    var detail: String?

    init(_ spoken: String, detail: String? = nil) {
        self.spoken = spoken
        self.detail = detail
    }

    var errorDescription: String? { spoken }

    static let noInternetClaudeMode = AIError("No internet. Switch to Local or Auto mode.")
    static let gemmaNotDownloaded = AIError("The offline AI isn't downloaded yet. Download it in Settings.")
    static let gemmaComingSoon = AIError("The offline AI isn't in this version of the app yet. Notes still work. Install the Stage 2 build to ask questions.")
    static let gemmaInBackground = AIError("The offline AI can't run while the screen is locked. Unlock your phone and ask again.")
    static let missingKey = AIError("Claude mode needs an API key, and none is saved. Switch to Local mode, or add a key in Settings.")
}

/// Every AI engine streams its reply as small pieces of text.
protocol AIEngine: AnyObject {
    var kind: EngineKind { get }
    func streamReply(messages: [ChatMessage], system: String) -> AsyncThrowingStream<String, Error>
}
