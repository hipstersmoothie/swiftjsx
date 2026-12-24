import Foundation

/// Dollars per million tokens.
public struct ModelPrices: Codable, Sendable, Hashable {
    public var input: Double
    public var output: Double
    public var cacheRead: Double?
    public var cacheWrite: Double?

    public init(input: Double, output: Double, cacheRead: Double? = nil, cacheWrite: Double? = nil) {
        self.input = input
        self.output = output
        self.cacheRead = cacheRead
        self.cacheWrite = cacheWrite
    }
}

/// Which API a provider speaks.
public enum ProviderKind: String, Codable, Sendable, Hashable {
    /// Anthropic's Messages API.
    case anthropic
    /// OpenAI-style chat completions: OpenAI, OpenRouter, Groq, Together,
    /// DeepSeek, Mistral, Ollama, LM Studio…
    case openAICompatible
    /// Google's Gemini API (generateContent).
    case gemini
    /// Apple's on-device model (Foundation Models): free, offline, small.
    case onDevice
}

/// Where requests go, and the key for it (one per provider, in the Keychain).
public struct ProviderConfig: Codable, Sendable, Hashable, Identifiable {
    /// "anthropic", "openrouter", "openai", "custom".
    public var id: String
    public var name: String
    public var kind: ProviderKind
    public var baseURL: URL
    /// Local servers (Ollama, LM Studio) don't need one.
    public var needsKey: Bool

    public init(id: String, name: String, kind: ProviderKind, baseURL: URL, needsKey: Bool = true) {
        self.id = id
        self.name = name
        self.kind = kind
        self.baseURL = baseURL
        self.needsKey = needsKey
    }

    public static let anthropic = ProviderConfig(id: "anthropic", name: "Anthropic", kind: .anthropic,
                                                 baseURL: URL(string: "https://api.anthropic.com/v1")!)
    /// One key, every model (a good first suggestion for normal users).
    public static let openRouter = ProviderConfig(id: "openrouter", name: "OpenRouter", kind: .openAICompatible,
                                                  baseURL: URL(string: "https://openrouter.ai/api/v1")!)
    public static let openAI = ProviderConfig(id: "openai", name: "OpenAI", kind: .openAICompatible,
                                              baseURL: URL(string: "https://api.openai.com/v1")!)
    public static let gemini = ProviderConfig(id: "gemini", name: "Google Gemini", kind: .gemini,
                                              baseURL: URL(string: "https://generativelanguage.googleapis.com/v1beta")!)
    /// Apple Intelligence's model on this phone: no key, no network.
    public static let onDevice = ProviderConfig(id: "on-device", name: "On this device", kind: .onDevice,
                                                baseURL: URL(string: "on-device:")!, needsKey: false)
    /// Any OpenAI-compatible server (Ollama: http://<mac>:11434/v1).
    public static func custom(baseURL: URL, needsKey: Bool = false) -> ProviderConfig {
        ProviderConfig(id: "custom", name: "Custom", kind: .openAICompatible, baseURL: baseURL, needsKey: needsKey)
    }

    public static let builtIn: [ProviderConfig] = [.openRouter, .anthropic, .openAI, .gemini]
}

/// What the harness knows about a model, and adapts to.
public struct ModelPreset: Codable, Sendable, Hashable, Identifiable {
    /// The id the provider's API takes ("claude-sonnet-5-5", "deepseek/deepseek-chat").
    public var id: String
    public var name: String
    public var provider: ProviderConfig
    /// Context window, in tokens.
    public var contextTokens: Int
    /// The output limit per reply.
    public var maxOutputTokens: Int
    /// Takes images (screenshots of the preview); without it, the view tree only.
    public var vision: Bool
    /// Reliable native tool calls; without them, the text tool protocol.
    public var nativeTools: Bool
    /// Prompt caching that needs marking (Anthropic); OpenAI-style caching is automatic.
    public var caching: Bool
    /// Anthropic `output_config.effort` ("low"…"max"), when the model takes it.
    public var effort: String?
    /// Anthropic server-side refusal fallbacks (`fallbacks: "default"`).
    public var refusalFallback: Bool
    public var prices: ModelPrices?
    /// How it does on the eval set: "great", "good", "experimental", or nil (not measured).
    public var rating: String?

    public init(id: String, name: String, provider: ProviderConfig, contextTokens: Int, maxOutputTokens: Int,
                vision: Bool, nativeTools: Bool, caching: Bool = false, effort: String? = nil,
                refusalFallback: Bool = false, prices: ModelPrices? = nil, rating: String? = nil) {
        self.id = id
        self.name = name
        self.provider = provider
        self.contextTokens = contextTokens
        self.maxOutputTokens = maxOutputTokens
        self.vision = vision
        self.nativeTools = nativeTools
        self.caching = caching
        self.effort = effort
        self.refusalFallback = refusalFallback
        self.prices = prices
        self.rating = rating
    }

    /// Conservative defaults for a model the host doesn't know: a small
    /// context, no images, and the text tool protocol. The user can change them.
    public static func unknown(_ id: String, provider: ProviderConfig) -> ModelPreset {
        ModelPreset(id: id, name: id, provider: provider, contextTokens: 32_000, maxOutputTokens: 8_192,
                    vision: false, nativeTools: false)
    }

    /// Small contexts get the compact reference only and lose old tool output sooner.
    public var isSmallContext: Bool { contextTokens < 100_000 }

    /// What the eval set (evals/agent) measured, by model id: "great" makes
    /// every app; "good" makes most, cheaply. Unmeasured models have none.
    public static let evalRatings: [String: String] = [
        "claude-opus-5-6": "great",
        "claude-opus-5-5": "great",
        "anthropic/claude-opus-5.6": "great",
        "anthropic/claude-opus-5.5": "great",
        "claude-haiku-5-5": "good",
        "anthropic/claude-haiku-5.5": "good",
        "deepseek/deepseek-v4.1-flash": "good",
    ]

    /// How the rating reads in the model list.
    public var ratingLabel: String? {
        switch rating {
        case "great": "Best results"
        case "good": "Good and cheap"
        case "experimental": "Experimental"
        default: nil
        }
    }

    // MARK: Known models

    public static let claudeOpus = ModelPreset(
        id: "claude-opus-5-6", name: "Claude Opus 5.6", provider: .anthropic, contextTokens: 1_000_000,
        maxOutputTokens: 64_000, vision: true, nativeTools: true, caching: true, effort: "medium",
        refusalFallback: true, prices: ModelPrices(input: 4, output: 20, cacheRead: 0.20, cacheWrite: 5),
        rating: "great")
    public static let claudeSonnet = ModelPreset(
        id: "claude-sonnet-5-6", name: "Claude Sonnet 5.6", provider: .anthropic, contextTokens: 1_000_000,
        maxOutputTokens: 64_000, vision: true, nativeTools: true, caching: true, effort: "medium",
        refusalFallback: true, prices: ModelPrices(input: 2, output: 10, cacheRead: 0.10, cacheWrite: 2.5))
    public static let claudeHaiku = ModelPreset(
        id: "claude-haiku-5-5", name: "Claude Haiku 5.5", provider: .anthropic, contextTokens: 1_000_000,
        maxOutputTokens: 64_000, vision: true, nativeTools: true, caching: true, effort: "medium",
        prices: ModelPrices(input: 0.10, output: 0.50, cacheRead: 0.01, cacheWrite: 0.125))

    /// The same model through OpenRouter, for picking one before (or without) its catalog.
    public var onOpenRouter: ModelPreset {
        // "claude-opus-5-6" there is "anthropic/claude-opus-5.6".
        let parts = id.split(separator: "-")
        let slug = "anthropic/" + parts.dropLast(2).joined(separator: "-") + "-" + parts.suffix(2).joined(separator: ".")
        return ModelPreset(id: slug, name: "Anthropic: \(name)", provider: .openRouter, contextTokens: contextTokens,
                           maxOutputTokens: 32_000, vision: vision, nativeTools: nativeTools, prices: prices, rating: rating)
    }

    // Gemini (prices from Google's pricing page, 2026-12-15; Flash's double on 2027-01-01).
    public static let geminiHydrogen = ModelPreset(
        id: "gemini-4-hydrogen", name: "Gemini 4 Hydrogen", provider: .gemini, contextTokens: 1_000_000,
        maxOutputTokens: 64_000, vision: true, nativeTools: true,
        prices: ModelPrices(input: 1.50, output: 7.50, cacheRead: 0.075))
    public static let geminiNeon = ModelPreset(
        id: "gemini-4-neon", name: "Gemini 4 Neon", provider: .gemini, contextTokens: 1_000_000,
        maxOutputTokens: 64_000, vision: true, nativeTools: true,
        prices: ModelPrices(input: 3, output: 15, cacheRead: 0.15))
    public static let geminiFlash = ModelPreset(
        id: "gemini-3.8-flash", name: "Gemini 3.8 Flash", provider: .gemini, contextTokens: 1_000_000,
        maxOutputTokens: 64_000, vision: true, nativeTools: true, effort: "low",
        prices: ModelPrices(input: 1.50, output: 7.50, cacheRead: 0.15))

    /// The presets that ship; OpenRouter's catalog adds the rest (`OpenRouterCatalog`).
    public static let known: [ModelPreset] = [claudeOpus, claudeSonnet, claudeHaiku, geminiHydrogen, geminiNeon, geminiFlash]
}
