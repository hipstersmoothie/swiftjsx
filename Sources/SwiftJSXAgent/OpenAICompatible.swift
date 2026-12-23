import Foundation

/// Server-sent events: each `data:` line, with the `event:` before it.
enum SSE {
    static func post(_ request: URLRequest, session: URLSession,
                     onData: (_ event: String?, _ data: String) throws -> Bool) async throws {
        let (bytes, response) = try await session.bytes(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            var body = Data()
            for try await byte in bytes {
                body.append(byte)
                if body.count > 64_000 { break }
            }
            throw ProviderError.http(status: status, message: errorMessage(body))
        }
        var event: String?
        for try await line in bytes.lines {
            if line.hasPrefix("event:") {
                event = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
            } else if line.hasPrefix("data:") {
                let data = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                if try !onData(event, data) { break }
            }
        }
    }

    /// The message in an error body (`{"error": {"message": …}}` on both APIs).
    static func errorMessage(_ body: Data) -> String {
        if let json = JSON.parse(body) {
            if let message = json["error"]?["message"]?.string { return message }
            if let message = json["error"]?.string ?? json["message"]?.string { return message }
        }
        return String(decoding: body.prefix(500), as: UTF8.self)
    }
}

/// OpenAI-style chat completions, streamed: OpenAI, OpenRouter, Groq,
/// Together, DeepSeek, Mistral, Fireworks, Ollama, LM Studio…
public struct OpenAICompatibleProvider: ModelProvider {
    public let config: ProviderConfig
    let key: String?
    let session: URLSession

    public init(config: ProviderConfig, key: String?, session: URLSession = .shared) {
        self.config = config
        self.key = key
        self.session = session
    }

    public func send(_ request: ModelRequest, onEvent: @escaping @Sendable (StreamEvent) -> Void) async throws -> ModelReply {
        if config.needsKey && (key ?? "").isEmpty { throw ProviderError.missingKey(config.name) }
        var http = URLRequest(url: config.baseURL.appendingPathComponent("chat/completions"))
        http.httpMethod = "POST"
        http.timeoutInterval = 600
        http.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let key, !key.isEmpty { http.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        if config.id == "openrouter" {
            // OpenRouter's app attribution (a generic name, nothing about the user).
            http.setValue("SwiftJSX", forHTTPHeaderField: "X-Title")
        }
        http.httpBody = Data(Self.body(request, providerID: config.id).text.utf8)

        var text = ""
        var calls: [Int: (id: String, name: String, arguments: String)] = [:]
        var usage = Usage()
        var finish: String?
        var streamError: String?
        try await SSE.post(http, session: session) { _, data in
            if data == "[DONE]" { return false }
            guard let chunk = JSON.parse(data) else { return true }
            if let message = chunk["error"]?["message"]?.string {
                streamError = message
                return false
            }
            if let u = chunk["usage"], u != .null { usage = Self.usage(u) }
            guard let choice = chunk["choices"]?[0] else { return true }
            let delta = choice["delta"] ?? [:]
            if let piece = delta["content"]?.string, !piece.isEmpty {
                text += piece
                onEvent(.text(piece))
            }
            if delta["reasoning"]?.string?.isEmpty == false || delta["reasoning_content"]?.string?.isEmpty == false {
                onEvent(.thinking)
            }
            for call in delta["tool_calls"]?.array ?? [] {
                let index = call["index"]?.int ?? calls.count
                var current = calls[index] ?? (id: "", name: "", arguments: "")
                if let id = call["id"]?.string, !id.isEmpty { current.id = id }
                // Some servers repeat the name in every chunk.
                if let name = call["function"]?["name"]?.string, !name.isEmpty, current.name.isEmpty {
                    current.name = name
                    onEvent(.toolCall(name))
                }
                if let piece = call["function"]?["arguments"]?.string { current.arguments += piece }
                calls[index] = current
            }
            if let reason = choice["finish_reason"]?.string { finish = reason }
            return true
        }
        if let streamError { throw ProviderError.http(status: 200, message: streamError) }
        let toolCalls = calls.keys.sorted().compactMap { index -> ToolCall? in
            let call = calls[index]!
            guard !call.name.isEmpty else { return nil }
            return ToolCall(id: call.id.isEmpty ? "call_\(index)" : call.id, name: call.name, arguments: call.arguments)
        }
        let stop: StopReason = switch finish {
        case "length": .maxTokens
        case "content_filter": .refusal(nil)
        case "tool_calls": .toolUse
        case "stop", nil: toolCalls.isEmpty ? .endTurn : .toolUse
        case let other?: toolCalls.isEmpty ? .other(other) : .toolUse
        }
        return ModelReply(message: ChatMessage(role: .assistant, text: text, toolCalls: toolCalls), usage: usage, stop: stop)
    }

    static func usage(_ u: JSON) -> Usage {
        let prompt = u["prompt_tokens"]?.int ?? 0
        let cached = u["prompt_tokens_details"]?["cached_tokens"]?.int ?? 0
        let written = u["prompt_tokens_details"]?["cache_write_tokens"]?.int ?? 0
        return Usage(input: max(0, prompt - cached - written), output: u["completion_tokens"]?.int ?? 0, cacheRead: cached,
                     cacheWrite: written, reportedCost: u["cost"]?.number)
    }

    /// Whether prompt caching has to be asked for: Claude through OpenRouter. (The others there,
    /// and the other servers, cache on their own.) Without it every step of a request pays the
    /// whole conversation's full price again.
    static func marksCache(_ model: ModelPreset, providerID: String) -> Bool {
        providerID == "openrouter" && model.id.drop(while: { $0 == "~" }).hasPrefix("anthropic/")
    }

    /// The request body (internal for tests).
    static func body(_ request: ModelRequest, providerID: String) -> JSON {
        // As for Anthropic itself: the stable prefix (tools and system prompt) is cached on its
        // own, and the conversation so far at its last block (`cache_control` on the body).
        let marksCache = marksCache(request.model, providerID: providerID)
        let system: JSON = marksCache
            ? [["type": "text", "text": .string(request.system), "cache_control": ["type": "ephemeral"]]]
            : .string(request.system)
        var messages: [JSON] = [["role": "system", "content": system]]
        // Images from tool results go in a user message after the run of tool messages.
        var pendingImages: [(String, Data)] = []
        func flushImages() {
            guard !pendingImages.isEmpty else { return }
            var parts: [JSON] = []
            for (tool, png) in pendingImages {
                parts.append(["type": "text", "text": .string("Image from \(tool):")])
                parts.append(imagePart(png))
            }
            messages.append(["role": "user", "content": .array(parts)])
            pendingImages = []
        }
        for message in request.messages {
            if message.role != .tool { flushImages() }
            switch message.role {
            case .user:
                if message.images.isEmpty || !request.model.vision {
                    messages.append(["role": "user", "content": .string(message.text)])
                } else {
                    messages.append(["role": "user", "content": .array([["type": "text", "text": .string(message.text)]] + message.images.map(imagePart))])
                }
            case .assistant:
                var m: [String: JSON] = ["role": "assistant", "content": message.text.isEmpty ? .null : .string(message.text)]
                if !message.toolCalls.isEmpty {
                    m["tool_calls"] = .array(message.toolCalls.map { call in
                        ["id": .string(call.id), "type": "function",
                         "function": ["name": .string(call.name), "arguments": .string(call.arguments.isEmpty ? "{}" : call.arguments)]]
                    })
                }
                messages.append(.object(m))
            case .tool:
                messages.append(["role": "tool", "tool_call_id": .string(message.toolCallID ?? ""), "content": .string(message.text)])
                if request.model.vision {
                    for png in message.images { pendingImages.append((message.toolName ?? "the tool", png)) }
                }
            }
        }
        flushImages()
        var body: [String: JSON] = [
            "model": .string(request.model.id),
            "messages": .array(messages),
            "stream": true,
            "stream_options": ["include_usage": true],
        ]
        // OpenAI's newer models take max_completion_tokens; everyone else max_tokens.
        body[providerID == "openai" ? "max_completion_tokens" : "max_tokens"] = .number(Double(request.model.maxOutputTokens))
        if providerID == "openrouter" { body["usage"] = ["include": true] }
        if marksCache { body["cache_control"] = ["type": "ephemeral"] }
        if !request.tools.isEmpty {
            body["tools"] = .array(request.tools.map { tool in
                ["type": "function", "function": ["name": .string(tool.name), "description": .string(tool.description), "parameters": tool.parameters]]
            })
        }
        return .object(body)
    }

    static func imagePart(_ png: Data) -> JSON {
        ["type": "image_url", "image_url": ["url": .string("data:image/png;base64," + png.base64EncodedString())]]
    }
}
