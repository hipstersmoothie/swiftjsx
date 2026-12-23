import Foundation

/// Whether an API key works, asked of its provider with a free request (no tokens used),
/// so a mistyped key is caught where it's pasted and not halfway through the first app.
public enum KeyCheck {
    public enum Result: Sendable, Equatable {
        case works
        /// The key's fine, but its account has nothing to spend.
        case noCredit
        case rejected
        /// It couldn't be asked (offline, the provider is down): the key may be fine.
        case unknown(String)
    }

    public static func check(_ key: String, for provider: ProviderConfig, session: URLSession = .shared) async -> Result {
        guard let request = request(key, for: provider) else { return .works }
        do {
            let (data, response) = try await session.data(for: request)
            let result = interpret(status: (response as? HTTPURLResponse)?.statusCode ?? 0, data: data, provider: provider)
            guard result == .works, provider.id == "openrouter" else { return result }
            // OpenRouter also says what's left to spend.
            var credits = request
            credits.url = provider.baseURL.appendingPathComponent("credits")
            guard let (data, response) = try? await session.data(for: credits), (response as? HTTPURLResponse)?.statusCode == 200 else { return .works }
            return hasCredit(data) ? .works : .noCredit
        } catch {
            return .unknown(error.localizedDescription)
        }
    }

    /// The request that says whether a key is good (nil: nothing to ask, like a custom server).
    static func request(_ key: String, for provider: ProviderConfig) -> URLRequest? {
        func get(_ path: String, _ header: String, _ value: String) -> URLRequest {
            var request = URLRequest(url: provider.baseURL.appendingPathComponent(path), timeoutInterval: 15)
            request.setValue(value, forHTTPHeaderField: header)
            return request
        }
        switch provider.id {
        case "openrouter": return get("key", "Authorization", "Bearer \(key)")
        case "openai": return get("models", "Authorization", "Bearer \(key)")
        case "gemini": return get("models", "x-goog-api-key", key)
        case "anthropic":
            var request = get("models", "x-api-key", key)
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            return request
        default: return nil
        }
    }

    static func interpret(status: Int, data: Data, provider: ProviderConfig) -> Result {
        switch status {
        case 200..<300: .works
        // Google answers a bad key with a 400 that says so.
        case 400 where provider.id == "gemini": .rejected
        case 401, 403: .rejected
        case 402: .noCredit
        default: .unknown("\(provider.name) answered with an error (\(status)).")
        }
    }

    /// OpenRouter's /credits: what was bought, less what was used.
    static func hasCredit(_ data: Data) -> Bool {
        guard let credits = JSON.parse(data)?["data"], let bought = credits["total_credits"]?.number, let used = credits["total_usage"]?.number else { return true }
        return bought - used > 0.001
    }
}
