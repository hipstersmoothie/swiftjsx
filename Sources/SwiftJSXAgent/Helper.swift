import Foundation

/// A name, icon and description for an app.
public struct AppIdentity: Sendable, Hashable {
    public var name: String
    /// An SF Symbol.
    public var symbol: String
    public var color: String
    public var description: String

    public init(name: String, symbol: String, color: String, description: String) {
        self.name = name
        self.symbol = symbol
        self.color = color
        self.description = description
    }
}

/// Small jobs for a second model, so they don't cost a call to the builder: by default
/// Apple's on-device model (free, offline), or any model the person picks.
/// - Naming a new app from the first request (name, icon, description), while the builder
///   works on it.
/// - Suggesting what to ask for next, under the composer.
/// Summarizing long conversations stays with the builder: its summary reuses the cached
/// conversation, and the on-device model's context is far too small for it.
public struct Helper: Sendable {
    public let model: ModelPreset
    let provider: ModelProvider

    public init(model: ModelPreset, provider: ModelProvider) {
        self.model = model
        self.provider = provider
    }

    /// The colors app icons come in.
    public static let colors = ["red", "orange", "yellow", "green", "mint", "teal", "cyan", "blue", "indigo",
                                "purple", "pink", "brown", "gray"]

    /// A name, icon and description for a new app from what the person asked for.
    /// `isSymbol` says whether an SF Symbol exists (the host checks); unknown ones become
    /// "sparkles".
    public func nameApp(for request: String, isSymbol: @Sendable (String) -> Bool = { _ in true }) async throws -> (AppIdentity, Usage) {
        let system = """
        You name tiny phone apps that someone is about to make. Reply with JSON only, no other text:
        {"name": "1 to 3 words, Title Case", "symbol": "an SF Symbols name that fits, like drop.fill", \
        "color": "one of \(Self.colors.joined(separator: ", "))", "description": "one sentence under 80 characters saying what it does"}
        """
        let (text, usage) = try await ask(system, "The app they asked for: \(request)")
        guard let json = Self.object(in: text), var name = json["name"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.isEmpty else { throw ProviderError.badResponse("no name in \(text.prefix(200))") }
        name = String(name.prefix(30))
        let symbol = json["symbol"]?.string.flatMap { isSymbol($0) ? $0 : nil } ?? "sparkles"
        let color = json["color"]?.string.map { $0.lowercased() }.flatMap { Self.colors.contains($0) ? $0 : nil } ?? "indigo"
        let description = String((json["description"]?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))
        return (AppIdentity(name: name, symbol: symbol, color: color, description: description), usage)
    }

    /// Up to three short things to ask for next, in the person's voice.
    public func suggestions(app: String, description: String?, lastRequest: String?, lastReply: String?) async throws -> ([String], Usage) {
        let system = """
        You suggest what someone might ask for next while they make a tiny phone app by describing it. \
        Reply with JSON only, no other text: {"ideas": ["three short requests in their voice, each under 40 characters"]}. \
        Each idea is one small, concrete change to this app, like "Add a dark mode" or "Save my best score". \
        Don't repeat what was already done.
        """
        var context = "App: \(app)"
        if let description, !description.isEmpty { context += " (\(description))" }
        if let lastRequest { context += "\nTheir last request: \(lastRequest)" }
        if let lastReply, !lastReply.isEmpty { context += "\nWhat was done: \(lastReply.prefix(600))" }
        let (text, usage) = try await ask(system, context)
        let ideas = (Self.object(in: text)?["ideas"]?.array ?? []).compactMap(\.string)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines.union(.init(charactersIn: "\"."))) }
            .filter { !$0.isEmpty && $0.count <= 60 }
        return (Array(ideas.prefix(3)), usage)
    }

    private func ask(_ system: String, _ prompt: String) async throws -> (String, Usage) {
        var model = model
        model.maxOutputTokens = min(model.maxOutputTokens, 400)
        model.effort = model.provider.kind == .anthropic ? "low" : model.effort
        let reply = try await provider.send(ModelRequest(system: system, messages: [.user(prompt)], tools: [], model: model)) { _ in }
        if case .refusal = reply.stop { throw ProviderError.badResponse("the helper declined") }
        return (reply.message.text, reply.usage)
    }

    /// The first JSON object in a reply (models wrap it in prose or code fences).
    static func object(in text: String) -> JSON? {
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end else { return nil }
        return JSON.parse(String(text[start...end]))
    }
}

/// Which helper model to use.
public enum HelperSetting: Codable, Sendable, Hashable {
    /// The on-device model when this device has it, otherwise none.
    case automatic
    case off
    case model(ModelPreset)
}

extension AgentSettings {
    /// The helper, when there is one to use.
    public func helper(keys: (String) -> String? = APIKeys.get) -> Helper? {
        switch helperSetting ?? .automatic {
        case .off:
            return nil
        case .automatic:
            return OnDeviceProvider.isAvailable ? Helper(model: .onDevice, provider: OnDeviceProvider()) : nil
        case .model(let model):
            let key = keys(model.provider.id)
            if model.provider.needsKey && (key ?? "").isEmpty { return nil }
            return Helper(model: model, provider: Agent.provider(for: model, key: key))
        }
    }
}
