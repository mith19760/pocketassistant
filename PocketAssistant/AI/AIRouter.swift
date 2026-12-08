import Foundation
import Network
import Combine

/// Watches the internet connection (NWPathMonitor) off the main thread.
final class NetworkMonitor {
    var onChange: (@MainActor (Bool) -> Void)?
    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "PocketAssistant.network")

    func start() {
        monitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            guard let callback = self?.onChange else { return }
            Task { @MainActor in callback(online) }
        }
        monitor.start(queue: queue)
    }
}

/// Picks which AI answers: Claude (online) or Gemma (on-device), based on the
/// Claude | Local | Auto setting and the connection.
@MainActor
final class AIRouter: ObservableObject {
    @Published private(set) var isOnline = true
    @Published private(set) var isLoadingGemma = false

    /// Called once per real change (not for the first reading).
    var onConnectivityChange: (@MainActor (Bool) -> Void)?

    let claude = ClaudeEngine()
    let gemma = GemmaEngine()

    private let settings: AppSettings
    private let downloader: ModelDownloader
    private let monitor = NetworkMonitor()
    private var hasFirstReading = false

    init(settings: AppSettings, downloader: ModelDownloader) {
        self.settings = settings
        self.downloader = downloader
        monitor.onChange = { [weak self] online in self?.connectivity(online) }
        monitor.start()
    }

    private func connectivity(_ online: Bool) {
        if !hasFirstReading {
            hasFirstReading = true
            isOnline = online
            return
        }
        guard online != isOnline else { return }
        isOnline = online
        onConnectivityChange?(online)
    }

    private func prepareClaude() -> ClaudeEngine {
        claude.modelID = settings.claudeModel
        claude.apiKey = KeychainHelper.loadAPIKey()
        return claude
    }

    /// The engine for the next answer, or a sentence explaining why none is available.
    func engineForReply() async -> Result<any AIEngine, AIError> {
        switch settings.aiMode {
        case .claude:
            guard KeychainHelper.hasAPIKey else { return .failure(.missingKey) }
            guard isOnline else { return .failure(.noInternetClaudeMode) }
            return .success(prepareClaude())
        case .local:
            return await prepareGemma()
        case .auto:
            // Claude only when online AND a key is saved; otherwise the offline AI.
            if isOnline && KeychainHelper.hasAPIKey {
                return .success(prepareClaude())
            }
            return await prepareGemma()
        }
    }

    /// Makes sure Gemma is downloaded and loaded in memory.
    func prepareGemma() async -> Result<any AIEngine, AIError> {
        guard GemmaEngine.isAvailableInThisBuild else { return .failure(.gemmaComingSoon) }
        guard downloader.isDownloaded else { return .failure(.gemmaNotDownloaded) }
        if !gemma.isLoaded {
            isLoadingGemma = true
            defer { isLoadingGemma = false }
            do {
                try await gemma.load(from: downloader.modelFolder, weightsBytes: downloader.weightsBytes())
            } catch let error as AIError {
                return .failure(error)
            } catch {
                return .failure(AIError("The offline AI couldn't load.", detail: error.localizedDescription))
            }
        }
        return .success(gemma)
    }

    /// Engine for writing note titles: Claude when a key is saved and you're online, else a loaded Gemma,
    /// else none (the note keeps its first words as the title).
    func titleEngine() -> (any AIEngine)? {
        if isOnline && KeychainHelper.hasAPIKey && settings.aiMode != .local { return prepareClaude() }
        if gemma.isLoaded { return gemma }
        if isOnline && KeychainHelper.hasAPIKey { return prepareClaude() }
        return nil
    }

    func unloadGemma() {
        gemma.unload()
    }
}
