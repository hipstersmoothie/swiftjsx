import Foundation

/// Google's Gemini API (`generateContent`, streamed over SSE), native: thought signatures
/// kept and replayed, tool schemas as plain JSON Schema (`parametersJsonSchema`), tool
/// results with screenshots inside them (`functionResponse.parts`), thinking levels, and
/// the implicit cache counted as cache reads.
public struct GeminiProvider: ModelProvider {
    public let config: ProviderConfig
    let key: String?
    let session: URLSession

    public init(config: ProviderConfig = .gemini, key: String?, session: URLSession = .shared) {
        self.config = config
        self.key = key
        self.session = session
    }

    /// Ids made up for calls the model sent without one (they aren't sent back).
    static let localIDPrefix = "gemini-local-"

    public func send(_ request: ModelRequest, onEvent: @escaping @Sendable (StreamEvent) -> Void) async throws -> ModelReply {
        guard let key, !key.isEmpty else { throw ProviderError.missingKey(config.name) }
        let path = "models/\(request.model.id):streamGenerateContent"
        var components = URLComponents(url: config.baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "alt", value: "sse")]
        var http = URLRequest(url: components.url!)
        http.httpMethod = "POST"
        http.timeoutInterval = 600
        http.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // In a header, not the URL, so it stays out of logs.
        http.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        http.httpBody = Data(Self.body(request).text.utf8)

        var parts: [[String: JSON]] = []
        var finishReason: String?
        var blockReason: String?
        var usage = Usage()
        try await SSE.post(http, session: session) { _, data in
            guard let chunk = JSON.parse(data) else { return true }
            if let error = chunk["error"] {
                throw ProviderError.http(status: error["code"]?.int ?? 500, message: error["message"]?.string ?? data)
            }
            if let reason = chunk["promptFeedback"]?["blockReason"]?.string { blockReason = reason }
            if let u = chunk["usageMetadata"] { usage = Self.usage(u) }
            guard let candidate = chunk["candidates"]?[0] else { return true }
            for part in candidate["content"]?["parts"]?.array ?? [] {
                guard let part = part.object else { continue }
                Self.merge(part, into: &parts)
                if part["thought"]?.bool == true { onEvent(.thinking) }
                else if let text = part["text"]?.string, !text.isEmpty { onEvent(.text(text)) }
                if let name = part["functionCall"]?["name"]?.string { onEvent(.toolCall(name)) }
            }
            if let reason = candidate["finishReason"]?.string { finishReason = reason }
            return true
        }

        var text = ""
        var calls: [ToolCall] = []
        for (index, part) in parts.enumerated() {
            if let call = part["functionCall"] {
                let id = call["id"]?.string ?? "\(Self.localIDPrefix)\(index)"
                calls.append(ToolCall(id: id, name: call["name"]?.string ?? "", arguments: (call["args"] ?? [:]).text))
            } else if part["thought"]?.bool != true, let piece = part["text"]?.string {
                text += piece
            }
        }
        let stop: StopReason
        if let blockReason {
            stop = .refusal("The prompt was blocked (\(blockReason)).")
        } else {
            switch finishReason {
            case "MAX_TOKENS": stop = .maxTokens
            case "SAFETY", "PROHIBITED_CONTENT", "BLOCKLIST", "SPII", "RECITATION", "IMAGE_SAFETY":
                stop = .refusal("Gemini stopped (\(finishReason!)).")
            case "STOP", nil: stop = calls.isEmpty ? .endTurn : .toolUse
            case let other?: stop = calls.isEmpty ? .other(other) : .toolUse
            }
        }
        let message = ChatMessage(role: .assistant, text: text, toolCalls: calls,
                                  native: .init(provider: "gemini", content: .array(parts.map(JSON.object))))
        return ModelReply(message: message, usage: usage, stop: stop)
    }

    /// Streamed parts become the reply's parts: text pieces join the text part before them
    /// (same kind, no signature yet); calls and signed parts stay whole. A signature that
    /// comes on its own (an empty text part) sticks to the part before it when that one
    /// has none, so replaying gives the model back what it wrote.
    static func merge(_ part: [String: JSON], into parts: inout [[String: JSON]]) {
        let isThought = part["thought"]?.bool == true
        if let piece = part["text"]?.string, part["functionCall"] == nil, var last = parts.last,
           last["functionCall"] == nil, let lastText = last["text"]?.string,
           (last["thought"]?.bool == true) == isThought, last["thoughtSignature"] == nil {
            last["text"] = .string(lastText + piece)
            if let signature = part["thoughtSignature"] { last["thoughtSignature"] = signature }
            parts[parts.count - 1] = last
            return
        }
        if part["text"]?.string == "", part["functionCall"] == nil, let signature = part["thoughtSignature"],
           var last = parts.last, last["thoughtSignature"] == nil {
            last["thoughtSignature"] = signature
            parts[parts.count - 1] = last
            return
        }
        parts.append(part)
    }

    /// `promptTokenCount` includes the cached part; thoughts are billed as output.
    static func usage(_ u: JSON) -> Usage {
        let prompt = (u["promptTokenCount"]?.int ?? 0) + (u["toolUsePromptTokenCount"]?.int ?? 0)
        let cached = u["cachedContentTokenCount"]?.int ?? 0
        return Usage(input: max(0, prompt - cached),
                     output: (u["candidatesTokenCount"]?.int ?? 0) + (u["thoughtsTokenCount"]?.int ?? 0),
                     cacheRead: cached)
    }

    /// The request body (internal for tests).
    static func body(_ request: ModelRequest) -> JSON {
        var contents: [[String: JSON]] = []
        func append(_ role: String, _ parts: [JSON]) {
            guard !parts.isEmpty else { return }
            if let last = contents.last, last["role"]?.string == role {
                contents[contents.count - 1]["parts"] = .array((last["parts"]?.array ?? []) + parts)
            } else {
                contents.append(["role": .string(role), "parts": .array(parts)])
            }
        }
        let vision = request.model.vision
        for message in request.messages {
            switch message.role {
            case .user:
                var parts: [JSON] = vision ? message.images.map(imagePart) : []
                if !message.text.isEmpty { parts.append(["text": .string(message.text)]) }
                append("user", parts)
            case .assistant:
                if let native = message.native, native.provider == "gemini", let parts = native.content.array {
                    append("model", parts)
                } else {
                    var parts: [JSON] = []
                    if !message.text.isEmpty { parts.append(["text": .string(message.text)]) }
                    for call in message.toolCalls {
                        var functionCall: [String: JSON] = ["name": .string(call.name), "args": call.parsedArguments ?? [:]]
                        if !call.id.hasPrefix(localIDPrefix) { functionCall["id"] = .string(call.id) }
                        parts.append(["functionCall": .object(functionCall)])
                    }
                    append("model", parts)
                }
            case .tool:
                let output: JSON = .string(message.text.isEmpty ? "(no output)" : message.text)
                var response: [String: JSON] = [
                    "name": .string(message.toolName ?? ""),
                    "response": message.isError ? ["error": output] : ["output": output],
                ]
                if let id = message.toolCallID, !id.hasPrefix(localIDPrefix) { response["id"] = .string(id) }
                if vision, !message.images.isEmpty {
                    response["parts"] = .array(message.images.map { ["inlineData": ["mimeType": "image/png", "data": .string($0.base64EncodedString())]] })
                }
                append("user", [["functionResponse": .object(response)]])
            }
        }
        var generation: [String: JSON] = ["maxOutputTokens": .number(Double(request.model.maxOutputTokens))]
        if let effort = request.model.effort { generation["thinkingConfig"] = ["thinkingLevel": .string(effort.uppercased())] }
        var body: [String: JSON] = [
            "systemInstruction": ["parts": [["text": .string(request.system)]]],
            "contents": .array(contents.map(JSON.object)),
            "generationConfig": .object(generation),
        ]
        if !request.tools.isEmpty {
            body["tools"] = [["functionDeclarations": .array(request.tools.map { tool in
                ["name": .string(tool.name), "description": .string(tool.description), "parametersJsonSchema": tool.parameters]
            })]]
        }
        return .object(body)
    }

    static func imagePart(_ png: Data) -> JSON {
        ["inlineData": ["mimeType": "image/png", "data": .string(png.base64EncodedString())]]
    }
}
