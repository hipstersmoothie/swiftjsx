import Foundation

/// Anthropic's Messages API over raw HTTP (there's no official Swift SDK),
/// streamed. Prompt caching (the system prompt and tools, then the growing
/// conversation), effort, server-side refusal fallbacks, and the model's own
/// blocks (thinking, fallbacks) replayed unchanged on later requests.
public struct AnthropicProvider: ModelProvider {
    public static let apiVersion = "2026-10-21"
    public static let fallbackBeta = "server-side-fallback-2026-07-01"

    public let config: ProviderConfig
    let key: String?
    let session: URLSession

    public init(config: ProviderConfig = .anthropic, key: String?, session: URLSession = .shared) {
        self.config = config
        self.key = key
        self.session = session
    }

    public func send(_ request: ModelRequest, onEvent: @escaping @Sendable (StreamEvent) -> Void) async throws -> ModelReply {
        guard let key, !key.isEmpty else { throw ProviderError.missingKey(config.name) }
        var http = URLRequest(url: config.baseURL.appendingPathComponent("messages"))
        http.httpMethod = "POST"
        http.timeoutInterval = 600
        http.setValue("application/json", forHTTPHeaderField: "Content-Type")
        http.setValue(key, forHTTPHeaderField: "x-api-key")
        http.setValue(Self.apiVersion, forHTTPHeaderField: "anthropic-version")
        if request.model.refusalFallback { http.setValue(Self.fallbackBeta, forHTTPHeaderField: "anthropic-beta") }
        http.httpBody = Data(Self.body(request).text.utf8)

        // Content blocks by index, as they stream: the block's JSON, plus the
        // text / thinking / signature / tool input deltas appended to it.
        var blocks: [Int: [String: JSON]] = [:]
        var partialInputs: [Int: String] = [:]
        var usage = Usage()
        var stopReason: String?
        var stopExplanation: String?
        var streamError: (String, String)?
        try await SSE.post(http, session: session) { _, data in
            guard let event = JSON.parse(data), let type = event["type"]?.string else { return true }
            switch type {
            case "message_start":
                if let u = event["message"]?["usage"] { usage = Self.usage(u, into: usage) }
            case "content_block_start":
                guard let index = event["index"]?.int, let block = event["content_block"]?.object else { break }
                blocks[index] = block
                switch block["type"]?.string {
                case "tool_use": onEvent(.toolCall(block["name"]?.string ?? ""))
                case "thinking", "redacted_thinking": onEvent(.thinking)
                default: break
                }
            case "content_block_delta":
                guard let index = event["index"]?.int, let delta = event["delta"] else { break }
                switch delta["type"]?.string {
                case "text_delta":
                    let piece = delta["text"]?.string ?? ""
                    let text = blocks[index]?["text"]?.string ?? ""
                    blocks[index, default: ["type": "text"]]["text"] = .string(text + piece)
                    onEvent(.text(piece))
                case "thinking_delta":
                    let thinking = blocks[index]?["thinking"]?.string ?? ""
                    blocks[index]?["thinking"] = .string(thinking + (delta["thinking"]?.string ?? ""))
                case "signature_delta":
                    let signature = blocks[index]?["signature"]?.string ?? ""
                    blocks[index]?["signature"] = .string(signature + (delta["signature"]?.string ?? ""))
                case "input_json_delta":
                    partialInputs[index, default: ""] += delta["partial_json"]?.string ?? ""
                default:
                    break
                }
            case "message_delta":
                if let reason = event["delta"]?["stop_reason"]?.string { stopReason = reason }
                if let explanation = event["delta"]?["stop_details"]?["explanation"]?.string { stopExplanation = explanation }
                if let u = event["usage"] { usage = Self.usage(u, into: usage) }
            case "message_stop":
                return false
            case "error":
                streamError = (event["error"]?["type"]?.string ?? "error", event["error"]?["message"]?.string ?? data)
                return false
            default:
                break
            }
            return true
        }
        if let (kind, message) = streamError {
            throw ProviderError.http(status: kind == "overloaded_error" ? 529 : kind == "rate_limit_error" ? 429 : 500, message: message)
        }

        var content: [JSON] = []
        var text = ""
        var calls: [ToolCall] = []
        for index in blocks.keys.sorted() {
            var block = blocks[index]!
            if block["type"]?.string == "tool_use" {
                let arguments = partialInputs[index] ?? ""
                // Kept as written; the harness reports arguments that don't parse.
                calls.append(ToolCall(id: block["id"]?.string ?? "toolu_\(index)", name: block["name"]?.string ?? "", arguments: arguments))
                block["input"] = JSON.parse(arguments.isEmpty ? "{}" : arguments) ?? [:]
            }
            if block["type"]?.string == "text" { text += block["text"]?.string ?? "" }
            content.append(.object(block))
        }
        let stop: StopReason = switch stopReason {
        case "tool_use": .toolUse
        case "max_tokens": .maxTokens
        case "refusal": .refusal(stopExplanation)
        case "end_turn", "stop_sequence", nil: calls.isEmpty ? .endTurn : .toolUse
        case let other?: .other(other)
        }
        let message = ChatMessage(role: .assistant, text: text, toolCalls: calls,
                                  native: .init(provider: "anthropic", content: .array(content)))
        return ModelReply(message: message, usage: usage, stop: stop)
    }

    static func usage(_ u: JSON, into current: Usage) -> Usage {
        var usage = current
        if let n = u["input_tokens"]?.int { usage.input = n }
        if let n = u["output_tokens"]?.int { usage.output = n }
        if let n = u["cache_read_input_tokens"]?.int { usage.cacheRead = n }
        if let n = u["cache_creation_input_tokens"]?.int { usage.cacheWrite = n }
        return usage
    }

    /// The request body (internal for tests).
    static func body(_ request: ModelRequest) -> JSON {
        var messages: [[String: JSON]] = []
        func append(_ role: String, _ blocks: [JSON]) {
            guard !blocks.isEmpty else { return }
            // Consecutive messages of one role are one turn.
            if let last = messages.last, last["role"]?.string == role {
                messages[messages.count - 1]["content"] = .array((last["content"]?.array ?? []) + blocks)
            } else {
                messages.append(["role": .string(role), "content": .array(blocks)])
            }
        }
        let vision = request.model.vision
        for message in request.messages {
            switch message.role {
            case .user:
                var blocks: [JSON] = vision ? message.images.map(imageBlock) : []
                if !message.text.isEmpty { blocks.append(["type": "text", "text": .string(message.text)]) }
                append("user", blocks)
            case .assistant:
                if let native = message.native, native.provider == "anthropic", let blocks = native.content.array {
                    append("assistant", blocks)
                } else {
                    var blocks: [JSON] = []
                    if !message.text.isEmpty { blocks.append(["type": "text", "text": .string(message.text)]) }
                    for call in message.toolCalls {
                        blocks.append(["type": "tool_use", "id": .string(call.id), "name": .string(call.name),
                                       "input": call.parsedArguments ?? [:]])
                    }
                    append("assistant", blocks)
                }
            case .tool:
                var content: [JSON] = [["type": "text", "text": .string(message.text.isEmpty ? "(no output)" : message.text)]]
                if vision { content += message.images.map(imageBlock) }
                var block: [String: JSON] = ["type": "tool_result", "tool_use_id": .string(message.toolCallID ?? ""), "content": .array(content)]
                if message.isError { block["is_error"] = true }
                append("user", [.object(block)])
            }
        }
        var body: [String: JSON] = [
            "model": .string(request.model.id),
            "max_tokens": .number(Double(request.model.maxOutputTokens)),
            "stream": true,
            // The stable prefix (tools, then the system prompt) is cached on its own…
            "system": [["type": "text", "text": .string(request.system), "cache_control": ["type": "ephemeral"]]],
            "messages": .array(messages.map(JSON.object)),
        ]
        // …and the conversation so far, at its last block.
        if request.model.caching { body["cache_control"] = ["type": "ephemeral"] }
        if !request.tools.isEmpty {
            body["tools"] = .array(request.tools.map { tool in
                // Tool input (whole files) streams as it's written; the harness validates it.
                ["name": .string(tool.name), "description": .string(tool.description), "input_schema": tool.parameters,
                 "eager_input_streaming": true]
            })
        }
        if let effort = request.model.effort { body["output_config"] = ["effort": .string(effort)] }
        if request.model.refusalFallback { body["fallbacks"] = "default" }
        return .object(body)
    }

    static func imageBlock(_ png: Data) -> JSON {
        ["type": "image", "source": ["type": "base64", "media_type": "image/png", "data": .string(png.base64EncodedString())]]
    }
}
