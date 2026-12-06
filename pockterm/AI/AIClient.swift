import Foundation

/// Error from the AI HTTP layer, mapped to a user-readable message.
struct AIClientError: LocalizedError {
    let status: Int
    let detail: String

    /// Gemini turns a bad key away with 400, not 401, and says so in the body.
    private var keyRejected: Bool {
        status == 400 && (detail.contains("API_KEY_INVALID")
                          || detail.localizedCaseInsensitiveContains("valid API key"))
    }

    var errorDescription: String? {
        if keyRejected { return String(localized: "The API key was rejected. Check it in AI Settings.") }
        switch status {
        case 401, 403: return String(localized: "The API key was rejected. Check it in AI Settings.")
        // OpenRouter with an empty balance, and Gemini on a prepaid project
        // that has run out. The body is JSON noise to anyone reading it.
        case 402: return String(localized: "Your account with this provider is out of credit. Add credit in its billing settings.")
        case 404: return String(localized: "Unknown model. Check the model name in AI Settings.")
        case 429: return String(localized: "Rate limited by the provider. Try again shortly.")
        case 529: return String(localized: "The provider is overloaded. Try again shortly.")
        default:
            // The status code stays in Latin digits: it is an HTTP identifier
            // the user may quote in a bug report, not a count.
            let code = status.technicalDigits
            let trimmed = detail.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty
                ? String(localized: "Request failed (HTTP \(code)).")
                : String(localized: "Request failed (HTTP \(code)): \(String(trimmed.prefix(200)))")
        }
    }
}

/// Streams a chat completion over URLSession, yielding text deltas and
/// completed tool calls as they arrive.
actor AIClient {
    /// nonisolated: this touches no actor state. It builds a URLRequest from
    /// its arguments and hands back a stream, so isolating it to the actor only
    /// served to make the escaping closure a cross-isolation send.
    nonisolated func stream(_ request: ChatRequest, provider: AIProvider,
                            apiKey: String) -> AsyncThrowingStream<AIStreamEvent, Error> {
        guard let url = provider.baseURL else {
            return AsyncThrowingStream { $0.finish(throwing: MissingServerAddressError()) }
        }
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "POST"
        for (field, value) in RequestEncoder.headers(for: provider, apiKey: apiKey) {
            urlRequest.setValue(value, forHTTPHeaderField: field)
        }
        urlRequest.httpBody = try? JSONSerialization.data(
            withJSONObject: RequestEncoder.body(for: request, provider: provider))

        // Freeze it: the stream closure outlives this scope, and capturing a
        // mutable var would leave it modifiable from here while the task reads it.
        let builtRequest = urlRequest
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let (bytes, response) = try await URLSession.shared.bytes(for: builtRequest)
                    if let http = response as? HTTPURLResponse,
                       !(200..<300).contains(http.statusCode) {
                        var detail = ""
                        for try await line in bytes.lines {
                            detail += line
                            if detail.count > 2_000 { break }
                        }
                        throw AIClientError(status: http.statusCode, detail: detail)
                    }
                    let decoder = StreamDecoder(provider: provider)
                    for try await line in bytes.lines {
                        for event in decoder.events(from: line) { continuation.yield(event) }
                    }
                    for event in decoder.finish() { continuation.yield(event) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// One-token round trip used by the settings screen's "Test" button.
    func validate(provider: AIProvider, model: String, apiKey: String) async throws {
        let probe = ChatRequest(model: model, system: nil,
                                messages: [ChatMessage(role: .user, text: "hi")],
                                maxTokens: 1)
        for try await _ in stream(probe, provider: provider, apiKey: apiKey) { break }
    }
}
