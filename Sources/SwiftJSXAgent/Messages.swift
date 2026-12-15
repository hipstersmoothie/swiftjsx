import Foundation

/// JSON as data: tool schemas, tool arguments, provider-native blocks.
public enum JSON: Codable, Sendable, Hashable, ExpressibleByStringLiteral, ExpressibleByIntegerLiteral,
    ExpressibleByBooleanLiteral, ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral, ExpressibleByNilLiteral {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSON])
    case object([String: JSON])

    public init(stringLiteral value: String) { self = .string(value) }
    public init(integerLiteral value: Int) { self = .number(Double(value)) }
    public init(booleanLiteral value: Bool) { self = .bool(value) }
    public init(arrayLiteral elements: JSON...) { self = .array(elements) }
    public init(dictionaryLiteral elements: (String, JSON)...) { self = .object(Dictionary(elements) { $1 }) }
    public init(nilLiteral: ()) { self = .null }

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([JSON].self) { self = .array(a) }
        else { self = .object(try c.decode([String: JSON].self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let b): try c.encode(b)
        case .number(let n):
            if n == n.rounded(), abs(n) < 1e15 { try c.encode(Int64(n)) } else { try c.encode(n) }
        case .string(let s): try c.encode(s)
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        }
    }

    public subscript(key: String) -> JSON? {
        if case .object(let o) = self { return o[key] }
        return nil
    }

    public subscript(index: Int) -> JSON? {
        if case .array(let a) = self, a.indices.contains(index) { return a[index] }
        return nil
    }

    public var string: String? { if case .string(let s) = self { s } else { nil } }
    public var number: Double? { if case .number(let n) = self { n } else { nil } }
    public var int: Int? { number.map { Int($0) } }
    public var bool: Bool? { if case .bool(let b) = self { b } else { nil } }
    public var array: [JSON]? { if case .array(let a) = self { a } else { nil } }
    public var object: [String: JSON]? { if case .object(let o) = self { o } else { nil } }

    /// Compact JSON text (keys sorted, so the same value always encodes the same: cache-friendly).
    public var text: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? String(decoding: encoder.encode(self), as: UTF8.self)) ?? "null"
    }

    public static func parse(_ text: String) -> JSON? {
        try? JSONDecoder().decode(JSON.self, from: Data(text.utf8))
    }

    public static func parse(_ data: Data) -> JSON? {
        try? JSONDecoder().decode(JSON.self, from: data)
    }
}

/// A tool call the model made. `arguments` is the JSON text it wrote (which
/// may not parse: weak models and truncated output).
public struct ToolCall: Codable, Sendable, Hashable {
    public var id: String
    public var name: String
    public var arguments: String

    public init(id: String, name: String, arguments: String) {
        self.id = id
        self.name = name
        self.arguments = arguments
    }

    public var parsedArguments: JSON? { JSON.parse(arguments.isEmpty ? "{}" : arguments) }
}

/// One message in the provider-neutral conversation.
public struct ChatMessage: Codable, Sendable, Hashable {
    public enum Role: String, Codable, Sendable { case user, assistant, tool }

    public var role: Role
    public var text: String
    /// PNG images (user and tool messages; only sent to vision models).
    public var images: [Data]
    /// Assistant: the tools it called.
    public var toolCalls: [ToolCall]
    /// Tool: which call this answers.
    public var toolCallID: String?
    public var toolName: String?
    public var isError: Bool
    /// Assistant: the provider's own content blocks (thinking, signatures,
    /// fallbacks…), replayed unchanged to the same provider.
    public var native: Native?

    public struct Native: Codable, Sendable, Hashable {
        public var provider: String
        public var content: JSON
    }

    public init(role: Role, text: String = "", images: [Data] = [], toolCalls: [ToolCall] = [],
                toolCallID: String? = nil, toolName: String? = nil, isError: Bool = false, native: Native? = nil) {
        self.role = role
        self.text = text
        self.images = images
        self.toolCalls = toolCalls
        self.toolCallID = toolCallID
        self.toolName = toolName
        self.isError = isError
        self.native = native
    }

    public static func user(_ text: String, images: [Data] = []) -> ChatMessage {
        ChatMessage(role: .user, text: text, images: images)
    }

    public static func toolResult(_ call: ToolCall, _ text: String, images: [Data] = [], isError: Bool = false) -> ChatMessage {
        ChatMessage(role: .tool, text: text, images: images, toolCallID: call.id, toolName: call.name, isError: isError)
    }
}

/// A tool the model can call: a JSON Schema for its arguments.
public struct ToolSpec: Sendable, Hashable {
    public var name: String
    public var description: String
    public var parameters: JSON

    public init(name: String, description: String, parameters: JSON) {
        self.name = name
        self.description = description
        self.parameters = parameters
    }
}

/// Tokens one reply used.
public struct Usage: Codable, Sendable, Hashable {
    /// Input tokens at the full price (not read from or written to a cache).
    public var input = 0
    public var output = 0
    public var cacheRead = 0
    public var cacheWrite = 0
    /// What the provider says it cost (OpenRouter reports it), in dollars.
    public var reportedCost: Double?

    public init(input: Int = 0, output: Int = 0, cacheRead: Int = 0, cacheWrite: Int = 0, reportedCost: Double? = nil) {
        self.input = input
        self.output = output
        self.cacheRead = cacheRead
        self.cacheWrite = cacheWrite
        self.reportedCost = reportedCost
    }

    public var totalInput: Int { input + cacheRead + cacheWrite }
    public var total: Int { totalInput + output }

    public static func + (a: Usage, b: Usage) -> Usage {
        Usage(input: a.input + b.input, output: a.output + b.output, cacheRead: a.cacheRead + b.cacheRead,
              cacheWrite: a.cacheWrite + b.cacheWrite,
              reportedCost: a.reportedCost.map { $0 + (b.reportedCost ?? 0) } ?? b.reportedCost)
    }

    /// Dollars, from the provider's report or the model's prices.
    public func cost(_ prices: ModelPrices?) -> Double? {
        if let reportedCost { return reportedCost }
        guard let prices else { return nil }
        let m = 1_000_000.0
        return Double(input) * prices.input / m + Double(output) * prices.output / m
            + Double(cacheRead) * (prices.cacheRead ?? prices.input) / m
            + Double(cacheWrite) * (prices.cacheWrite ?? prices.input) / m
    }
}

/// Why a reply ended.
public enum StopReason: Codable, Sendable, Hashable {
    case endTurn
    case toolUse
    /// Hit the output limit (a tool call in it may be cut off).
    case maxTokens
    /// The model declined (with the provider's explanation when there is one).
    case refusal(String?)
    case other(String)
}

/// A whole reply.
public struct ModelReply: Sendable {
    public var message: ChatMessage
    public var usage: Usage
    public var stop: StopReason

    public init(message: ChatMessage, usage: Usage, stop: StopReason) {
        self.message = message
        self.usage = usage
        self.stop = stop
    }
}

/// What a reply streams while it's written.
public enum StreamEvent: Sendable {
    case text(String)
    /// The model started writing a call to this tool.
    case toolCall(String)
    case thinking
}

public struct ModelRequest: Sendable {
    public var system: String
    public var messages: [ChatMessage]
    public var tools: [ToolSpec]
    public var model: ModelPreset

    public init(system: String, messages: [ChatMessage], tools: [ToolSpec], model: ModelPreset) {
        self.system = system
        self.messages = messages
        self.tools = tools
        self.model = model
    }
}

/// A model API behind the neutral format.
public protocol ModelProvider: Sendable {
    func send(_ request: ModelRequest, onEvent: @escaping @Sendable (StreamEvent) -> Void) async throws -> ModelReply
}

public enum ProviderError: Error, CustomStringConvertible, Equatable {
    case http(status: Int, message: String)
    case badResponse(String)
    case missingKey(String)
    /// The model can't run here (the on-device model without Apple Intelligence).
    case unavailable(String)

    public var description: String {
        switch self {
        case .http(let status, let message):
            switch status {
            case 401, 403: "The API key was rejected (\(status)): \(message)"
            case 429: "Rate limited (429): \(message)"
            case 402: "Out of credit (402): \(message)"
            default: "The model's API failed (\(status)): \(message)"
            }
        case .badResponse(let message): "The model's API sent something unexpected: \(message)"
        case .missingKey(let provider): "No API key for \(provider). Add one in Settings."
        case .unavailable(let reason): reason
        }
    }

    /// Worth retrying after a pause (rate limits, overload, server errors).
    public var isTransient: Bool {
        if case .http(let status, _) = self { return status == 429 || status == 408 || status == 529 || status >= 500 }
        return false
    }
}
