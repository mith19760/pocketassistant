import Foundation
import UIKit
import os

// Stage 2 (project-gemma.yml) links the MLX Swift packages, which turns on the real engine.
// Stage 1 (project.yml) builds the stub at the bottom, so the app compiles without MLX.

#if canImport(MLXLLM) && canImport(MLXLMCommon) && canImport(MLXHuggingFace)

import MLXLLM
import MLXLMCommon
import MLXHuggingFace
import HuggingFace
import Tokenizers
#if canImport(MLX)
import MLX
#endif

/// Runs Google's Gemma 4 E2B (4-bit) on the iPhone GPU with MLX Swift.
final class GemmaEngine: AIEngine, @unchecked Sendable {
    static let isAvailableInThisBuild = true

    let kind: EngineKind = .gemma

    private let lock = NSLock()
    private var container: ModelContainer?
    private var loadedFrom: URL?

    var isLoaded: Bool {
        lock.lock(); defer { lock.unlock() }
        return container != nil
    }

    /// Loads the model into memory (takes a few seconds). Safe to call repeatedly.
    func load(from directory: URL, weightsBytes: Int64) async throws {
        lock.lock()
        let alreadyLoaded = container != nil && loadedFrom == directory
        lock.unlock()
        if alreadyLoaded { return }
        unload()

        // Memory check: the text model needs roughly 80% of the weight file size plus working space.
        let available = Int64(os_proc_available_memory())
        let needed = Int64(Double(weightsBytes) * 0.8) + 400_000_000
        if available > 0 && available < needed {
            let have = String(format: "%.1f", Double(available) / 1_000_000_000)
            let want = String(format: "%.1f", Double(needed) / 1_000_000_000)
            throw AIError("This iPhone doesn't have enough free memory for the offline AI. It needs about \(want) GB but only \(have) GB is available. Close other apps and try again, or use Claude mode.")
        }

        do {
            let loaded = try await LLMModelFactory.shared.loadContainer(
                from: directory,
                using: #huggingFaceTokenizerLoader()
            )
            lock.lock()
            container = loaded
            loadedFrom = directory
            lock.unlock()
        } catch {
            throw AIError("The offline AI couldn't load. Try deleting it in Settings and downloading it again.",
                          detail: String(describing: error))
        }
    }

    func unload() {
        lock.lock()
        container = nil
        loadedFrom = nil
        lock.unlock()
        #if canImport(MLX)
        Memory.clearCache()
        #endif
    }

    func streamReply(messages: [ChatMessage], system: String) -> AsyncThrowingStream<String, Error> {
        lock.lock()
        let model = container
        lock.unlock()

        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    guard let model else { throw AIError("The offline AI isn't loaded yet. Please try again.") }

                    // iOS does not allow GPU work while the app is in the background (screen locked).
                    let inBackground = await MainActor.run { UIApplication.shared.applicationState == .background }
                    if inBackground { throw AIError.gemmaInBackground }

                    var history = messages.filter { $0.role != .info }
                    guard let last = history.popLast(), last.role == .user else {
                        throw AIError("I didn't catch a question.")
                    }
                    let chatHistory: [Chat.Message] = history.map { message in
                        message.role == .user ? Chat.Message.user(message.text) : Chat.Message.assistant(message.text)
                    }

                    let session = ChatSession(
                        model,
                        instructions: system,
                        history: chatHistory,
                        generateParameters: GenerateParameters(maxTokens: 200, temperature: 0.6),
                        additionalContext: ["enable_thinking": false]
                    )

                    for try await piece in session.streamResponse(to: last.text) {
                        try Task.checkCancellation()
                        continuation.yield(piece)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

#else

/// Stage 1 placeholder: the offline AI is not part of this build yet.
final class GemmaEngine: AIEngine {
    static let isAvailableInThisBuild = false

    let kind: EngineKind = .gemma
    var isLoaded: Bool { false }

    func load(from directory: URL, weightsBytes: Int64) async throws {
        throw AIError.gemmaComingSoon
    }

    func unload() {}

    func streamReply(messages: [ChatMessage], system: String) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            continuation.finish(throwing: AIError.gemmaComingSoon)
        }
    }
}

#endif
