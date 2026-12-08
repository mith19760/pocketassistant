import Foundation

/// Talks to the Claude Messages API with streaming (server-sent events).
/// Uses Anthropic's server-side web search tool for current facts and company profiles.
final class ClaudeEngine: AIEngine {
    let kind: EngineKind = .claude

    /// Set by the router right before each request (on the main thread).
    var modelID = "claude-haiku-5-5"
    var apiKey: String?

    private static let endpoint = URL(string: "https://api.anthropic.com/v1/messages")!

    func streamReply(messages: [ChatMessage], system: String) -> AsyncThrowingStream<String, Error> {
        streamReply(messages: messages, system: system, webSearch: true)
    }

    func streamReply(messages: [ChatMessage], system: String, webSearch: Bool) -> AsyncThrowingStream<String, Error> {
        let model = modelID
        let key = apiKey
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await Self.run(model: model, key: key, messages: messages, system: system,
                                       webSearch: webSearch, simple: false, continuation: continuation)
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: Request

    private static func apiMessages(_ messages: [ChatMessage]) -> [[String: Any]] {
        // Claude needs alternating user/assistant turns that start and end with the user.
        var result: [[String: Any]] = []
        var lastRole = ""
        for m in messages where m.role != .info {
            let text = m.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let role = m.role == .user ? "user" : "assistant"
            if result.isEmpty && role == "assistant" { continue }
            if role == lastRole, var previous = result.popLast() {
                previous["content"] = ((previous["content"] as? String) ?? "") + "\n" + text
                result.append(previous)
            } else {
                result.append(["role": role, "content": text])
            }
            lastRole = role
        }
        while let last = result.last, (last["role"] as? String) == "assistant" { result.removeLast() }
        return result
    }

    private static func body(model: String, messages: [ChatMessage], system: String,
                              webSearch: Bool, simple: Bool) -> [String: Any] {
        var body: [String: Any] = [
            "model": model,
            "max_tokens": 1024,
            "stream": true,
            "system": system,
            "messages": apiMessages(messages)
        ]
        if webSearch {
            // Basic web search tool (works on Haiku, Sonnet and Opus; fastest for voice).
            let webSearchTool: [String: Any] = ["type": "web_search_20250305", "name": "web_search", "max_uses": 2]
            body["tools"] = [webSearchTool]
        }
        if !simple {
            // Keep spoken answers fast: low effort and (where allowed) no extended thinking.
            if model.contains("haiku") {
                body["thinking"] = ["type": "disabled"]
            } else if model.contains("sonnet") {
                body["thinking"] = ["type": "between_tools"]
            }
            body["output_config"] = ["effort": "low"]
        }
        return body
    }

    private static func run(model: String, key: String?, messages: [ChatMessage], system: String,
                            webSearch: Bool, simple: Bool,
                            continuation: AsyncThrowingStream<String, Error>.Continuation) async throws {
        guard let key, !key.isEmpty else { throw AIError.missingKey }

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = try JSONSerialization.data(
            withJSONObject: body(model: model, messages: messages, system: system, webSearch: webSearch, simple: simple))

        let result: (URLSession.AsyncBytes, URLResponse)
        do {
            result = try await URLSession.shared.bytes(for: request)
        } catch let error as URLError {
            if error.code == .cancelled { throw CancellationError() }
            if error.code == .notConnectedToInternet || error.code == .networkConnectionLost {
                throw AIError("No internet connection. Switch to Local or Auto mode.", detail: error.localizedDescription)
            }
            if error.code == .timedOut { throw AIError("Claude took too long to answer. Please try again.") }
            throw AIError("I couldn't reach Claude. Please try again.", detail: error.localizedDescription)
        }
        let (bytes, response) = result

        guard let http = response as? HTTPURLResponse else { throw AIError("Claude sent an unexpected reply.") }

        if http.statusCode != 200 {
            var data = Data()
            for try await byte in bytes {
                data.append(byte)
                if data.count > 32_000 { break }
            }
            let message = errorMessage(from: data)
            // If an optional feature is rejected, retry: first without thinking/effort settings,
            // then also without web search. Real errors (bad key, no credit) fail again and are reported.
            if http.statusCode == 400 && !message.lowercased().contains("credit") {
                if !simple {
                    try await run(model: model, key: key, messages: messages, system: system,
                                  webSearch: webSearch, simple: true, continuation: continuation)
                    return
                }
                if webSearch {
                    try await run(model: model, key: key, messages: messages, system: system,
                                  webSearch: false, simple: true, continuation: continuation)
                    return
                }
            }
            throw spokenError(status: http.statusCode, message: message)
        }

        for try await line in bytes.lines {
            try Task.checkCancellation()
            guard line.hasPrefix("data:") else { continue }
            let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            guard let data = payload.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let type = object["type"] as? String else { continue }

            switch type {
            case "content_block_delta":
                // Only plain answer text is spoken. Citations arrive as separate
                // "citations_delta" events and search results as their own blocks — both ignored.
                if let delta = object["delta"] as? [String: Any],
                   (delta["type"] as? String) == "text_delta",
                   let text = delta["text"] as? String {
                    continuation.yield(text)
                }
            case "error":
                let err = object["error"] as? [String: Any]
                let kind = err?["type"] as? String ?? ""
                if kind == "overloaded_error" { throw AIError("Claude is very busy right now. Please try again in a moment.") }
                throw AIError("Claude had a problem: \(err?["message"] as? String ?? "unknown error").")
            case "message_stop":
                return
            default:
                break
            }
        }
    }

    private static func errorMessage(from data: Data) -> String {
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let err = object["error"] as? [String: Any],
           let message = err["message"] as? String {
            return message
        }
        return String(data: data, encoding: .utf8) ?? ""
    }

    private static func spokenError(status: Int, message: String) -> AIError {
        switch status {
        case 401:
            return AIError("Claude rejected your API key. Check it in Settings.", detail: message)
        case 403:
            return AIError("Your Claude API key isn't allowed to do this.", detail: message)
        case 404:
            return AIError("That Claude model isn't available on your account. Pick another model in Settings.", detail: message)
        case 413:
            return AIError("That request was too long for Claude.", detail: message)
        case 429:
            return AIError("Claude's rate limit was reached. Please wait a moment and try again.", detail: message)
        case 400:
            if message.lowercased().contains("credit") {
                return AIError("Your Claude account is out of credit. Add credit in the Claude console.", detail: message)
            }
            return AIError("Claude couldn't handle that request.", detail: message)
        case 500...599:
            return AIError("Claude is having trouble right now. Please try again in a moment.", detail: message)
        default:
            return AIError("Claude returned error \(status).", detail: message)
        }
    }
}
