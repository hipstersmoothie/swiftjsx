import Foundation
import Security

/// API keys, one per provider, in the Keychain (this device only, never
/// synced or backed up in the clear).
public enum APIKeys {
    static let service = "dev.swiftjsx.api-keys"

    public static func get(_ provider: String) -> String? {
        var query = base(provider)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Saves the key (or removes it, for nil or an empty string).
    @discardableResult
    public static func set(_ key: String?, for provider: String) -> Bool {
        SecItemDelete(base(provider) as CFDictionary)
        guard let key = key?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty else { return true }
        var item = base(provider)
        item[kSecValueData as String] = Data(key.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(item as CFDictionary, nil)
        lastStatus = status
        return status == errSecSuccess
    }

    /// The Keychain's answer to the last save (-34018: the app isn't signed
    /// with a Keychain entitlement, like an unsigned simulator build).
    nonisolated(unsafe) public private(set) static var lastStatus: OSStatus = errSecSuccess

    public static func has(_ provider: String) -> Bool { get(provider) != nil }

    private static func base(_ provider: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: provider]
    }
}

/// Which provider and model the agent uses (the key is in `APIKeys`).
public struct AgentSettings: Codable, Sendable, Hashable {
    public var model: ModelPreset?
    /// The base URL of a custom OpenAI-compatible server (Ollama, LM Studio).
    public var customBaseURL: String?
    /// The model for small jobs (nil: automatic, the on-device model when there is one).
    public var helperSetting: HelperSetting?

    public init(model: ModelPreset? = nil, customBaseURL: String? = nil, helperSetting: HelperSetting? = nil) {
        self.model = model
        self.customBaseURL = customBaseURL
        self.helperSetting = helperSetting
    }

    static let defaultsKey = "agentSettings"

    public static func load(_ defaults: UserDefaults = .standard) -> AgentSettings {
        defaults.data(forKey: defaultsKey).flatMap { try? JSONDecoder().decode(AgentSettings.self, from: $0) } ?? AgentSettings()
    }

    public func save(_ defaults: UserDefaults = .standard) {
        defaults.set(try? JSONEncoder().encode(self), forKey: Self.defaultsKey)
    }

    /// The model, when it's usable: chosen, and with a key if its provider needs one.
    public func ready(keys: (String) -> String? = APIKeys.get) -> (model: ModelPreset, key: String?)? {
        guard let model else { return nil }
        let key = keys(model.provider.id)
        if model.provider.needsKey && (key ?? "").isEmpty { return nil }
        return (model, key)
    }
}

/// OpenRouter's public model list (no key needed), as presets: context,
/// output limit, images, tools and prices come from the catalog.
public enum OpenRouterCatalog {
    public static let url = URL(string: "https://openrouter.ai/api/v1/models")!

    public static func load(session: URLSession = .shared) async throws -> [ModelPreset] {
        let (data, response) = try await session.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw ProviderError.http(status: (response as? HTTPURLResponse)?.statusCode ?? 0, message: SSE.errorMessage(data))
        }
        return parse(data)
    }

    /// Text-output models only; sorted by name.
    public static func parse(_ data: Data) -> [ModelPreset] {
        guard let models = JSON.parse(data)?["data"]?.array else { return [] }
        return models.compactMap { m -> ModelPreset? in
            guard let id = m["id"]?.string else { return nil }
            let outputs = m["architecture"]?["output_modalities"]?.array?.compactMap(\.string) ?? ["text"]
            guard outputs.contains("text") else { return nil }
            let inputs = m["architecture"]?["input_modalities"]?.array?.compactMap(\.string) ?? []
            let parameters = m["supported_parameters"]?.array?.compactMap(\.string) ?? []
            let context = m["context_length"]?.int ?? 32_000
            let maxOutput = m["top_provider"]?["max_completion_tokens"]?.int ?? min(16_000, context / 4)
            func perMillion(_ key: String) -> Double? {
                (m["pricing"]?[key]?.string).flatMap(Double.init).map { $0 * 1_000_000 }
            }
            let prices = perMillion("prompt").map { input in
                ModelPrices(input: input, output: perMillion("completion") ?? 0,
                            cacheRead: perMillion("input_cache_read"), cacheWrite: perMillion("input_cache_write"))
            }
            return ModelPreset(id: id, name: m["name"]?.string ?? id, provider: .openRouter, contextTokens: context,
                               maxOutputTokens: min(maxOutput, 32_000), vision: inputs.contains("image"),
                               nativeTools: parameters.contains("tools"), prices: prices,
                               rating: ModelPreset.evalRatings[id])
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
