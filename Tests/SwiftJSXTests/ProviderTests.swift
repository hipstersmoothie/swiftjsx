import Foundation
import Testing
@testable import SwiftJSXAgent

/// A model API that answers with canned server-sent events and records what it was sent.
final class MockModelAPI: URLProtocol {
    struct Recorded: Sendable {
        let url: URL
        let headers: [String: String]
        let body: JSON
    }

    nonisolated(unsafe) static var status = 200
    nonisolated(unsafe) static var events: [String] = []
    nonisolated(unsafe) static var errorBody = ""
    nonisolated(unsafe) static var recorded: [Recorded] = []

    static var session: URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockModelAPI.self]
        return URLSession(configuration: configuration)
    }

    static func reset(events: [String], status: Int = 200, errorBody: String = "") {
        self.events = events
        self.status = status
        self.errorBody = errorBody
        recorded = []
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var body = Data()
        if let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 65_536)
            while stream.hasBytesAvailable {
                let n = stream.read(&buffer, maxLength: buffer.count)
                if n <= 0 { break }
                body.append(buffer, count: n)
            }
            stream.close()
        } else if let data = request.httpBody {
            body = data
        }
        Self.recorded.append(Recorded(url: request.url!, headers: request.allHTTPHeaderFields ?? [:], body: JSON.parse(body) ?? .null))
        let response = HTTPURLResponse(url: request.url!, statusCode: Self.status, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": Self.status == 200 ? "text/event-stream" : "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        let payload = Self.status == 200 ? Self.events.map { $0 + "\n\n" }.joined() : Self.errorBody
        client?.urlProtocol(self, didLoad: Data(payload.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

/// Collects stream events from a provider callback.
final class EventLog: @unchecked Sendable {
    private let lock = NSLock()
    private var events: [StreamEvent] = []
    func add(_ event: StreamEvent) { lock.withLock { events.append(event) } }
    var texts: [String] { lock.withLock { events.compactMap { if case .text(let t) = $0 { t } else { nil } } } }
    var toolNames: [String] { lock.withLock { events.compactMap { if case .toolCall(let n) = $0 { n } else { nil } } } }
}

/// A conversation with a tool call and a result (with an image), to check how each API is sent it.
func sampleRequest(_ model: ModelPreset) -> ModelRequest {
    let call = ToolCall(id: "call_1", name: "write_file", arguments: #"{"path":"App.tsx","content":"x"}"#)
    return ModelRequest(
        system: "You build apps.",
        messages: [
            .user("make a counter"),
            ChatMessage(role: .assistant, text: "Writing it.", toolCalls: [call]),
            .toolResult(call, "built, no errors", images: [Data([0x89, 0x50])], isError: false),
            .toolResult(ToolCall(id: "call_2", name: "read_file", arguments: "{}"), "No such file", isError: true),
        ],
        tools: [ToolSpec(name: "write_file", description: "Writes a file.",
                         parameters: ["type": "object", "properties": ["path": ["type": "string"]], "required": ["path"]])],
        model: model)
}

@Suite(.serialized) struct ProviderTests {
    // MARK: OpenAI-compatible

    @Test func openAICompatibleRequestAndStream() async throws {
        MockModelAPI.reset(events: [
            #"data: {"choices":[{"delta":{"role":"assistant","content":"Fixing "}}]}"#,
            #"data: {"choices":[{"delta":{"content":"it."}}]}"#,
            #"data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"call_9","function":{"name":"write_file","arguments":"{\"path\":"}}]}}]}"#,
            #"data: {"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"name":"write_file","arguments":"\"App.tsx\"}"}}]}}]}"#,
            #"data: {"choices":[{"delta":{},"finish_reason":"tool_calls"}]}"#,
            #"data: {"choices":[],"usage":{"prompt_tokens":1200,"completion_tokens":80,"prompt_tokens_details":{"cached_tokens":1000},"cost":0.0042}}"#,
            "data: [DONE]",
        ])
        let model = ModelPreset(id: "vendor/model", name: "M", provider: .openRouter, contextTokens: 100_000,
                                maxOutputTokens: 4_000, vision: true, nativeTools: true)
        let provider = OpenAICompatibleProvider(config: .openRouter, key: "sk-test", session: MockModelAPI.session)
        let log = EventLog()
        let reply = try await provider.send(sampleRequest(model)) { log.add($0) }

        #expect(reply.message.text == "Fixing it.")
        #expect(log.texts == ["Fixing ", "it."])
        #expect(log.toolNames == ["write_file"], "the name is announced once")
        #expect(reply.message.toolCalls == [ToolCall(id: "call_9", name: "write_file", arguments: #"{"path":"App.tsx"}"#)])
        #expect(reply.stop == .toolUse)
        #expect(reply.usage == Usage(input: 200, output: 80, cacheRead: 1_000, reportedCost: 0.0042))
        #expect(reply.usage.cost(nil) == 0.0042, "OpenRouter's own cost wins")

        let sent = try #require(MockModelAPI.recorded.first)
        #expect(sent.url.absoluteString == "https://openrouter.ai/api/v1/chat/completions")
        #expect(sent.headers["Authorization"] == "Bearer sk-test")
        #expect(sent.headers["X-Title"] == "SwiftJSX")
        let body = sent.body
        #expect(body["model"]?.string == "vendor/model")
        #expect(body["max_tokens"]?.int == 4_000)
        #expect(body["usage"]?["include"]?.bool == true)
        let messages = try #require(body["messages"]?.array)
        #expect(messages.map { $0["role"]?.string ?? "" } == ["system", "user", "assistant", "tool", "tool", "user"])
        #expect(messages[2]["tool_calls"]?[0]?["function"]?["name"]?.string == "write_file")
        #expect(messages[3]["tool_call_id"]?.string == "call_1")
        // The screenshot follows the tool messages as a user message.
        #expect(messages[5]["content"]?[1]?["image_url"]?["url"]?.string?.hasPrefix("data:image/png;base64,") == true)
        #expect(body["tools"]?[0]?["function"]?["name"]?.string == "write_file")
    }

    @Test func openAIUsesMaxCompletionTokensAndErrorsAreReadable() async throws {
        let model = ModelPreset(id: "gpt-x", name: "GPT", provider: .openAI, contextTokens: 100_000,
                                maxOutputTokens: 4_000, vision: false, nativeTools: true)
        let body = OpenAICompatibleProvider.body(sampleRequest(model), providerID: "openai")
        #expect(body["max_completion_tokens"]?.int == 4_000 && body["max_tokens"] == nil)
        // No vision: no image message.
        #expect(body["messages"]?.array?.count == 5)

        MockModelAPI.reset(events: [], status: 429, errorBody: #"{"error":{"message":"Slow down"}}"#)
        let provider = OpenAICompatibleProvider(config: .openAI, key: "k", session: MockModelAPI.session)
        await #expect(throws: ProviderError.http(status: 429, message: "Slow down")) {
            try await provider.send(sampleRequest(model)) { _ in }
        }
        #expect(ProviderError.http(status: 429, message: "").isTransient)
        #expect(!ProviderError.http(status: 401, message: "").isTransient)
    }

    // MARK: Anthropic

    @Test func anthropicRequestAndStream() async throws {
        MockModelAPI.reset(events: [
            "event: message_start\n" + #"data: {"type":"message_start","message":{"usage":{"input_tokens":50,"cache_read_input_tokens":9000,"cache_creation_input_tokens":300,"output_tokens":1}}}"#,
            "event: content_block_start\n" + #"data: {"type":"content_block_start","index":0,"content_block":{"type":"thinking","thinking":"","signature":""}}"#,
            "event: content_block_delta\n" + #"data: {"type":"content_block_delta","index":0,"delta":{"type":"signature_delta","signature":"sig=="}}"#,
            "event: content_block_start\n" + #"data: {"type":"content_block_start","index":1,"content_block":{"type":"text","text":""}}"#,
            "event: content_block_delta\n" + #"data: {"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"On it."}}"#,
            "event: content_block_start\n" + #"data: {"type":"content_block_start","index":2,"content_block":{"type":"tool_use","id":"toolu_1","name":"write_file","input":{}}}"#,
            "event: content_block_delta\n" + #"data: {"type":"content_block_delta","index":2,"delta":{"type":"input_json_delta","partial_json":"{\"path\": \"App"}}"#,
            "event: content_block_delta\n" + #"data: {"type":"content_block_delta","index":2,"delta":{"type":"input_json_delta","partial_json":".tsx\"}"}}"#,
            "event: message_delta\n" + #"data: {"type":"message_delta","delta":{"stop_reason":"tool_use"},"usage":{"output_tokens":120}}"#,
            "event: message_stop\n" + #"data: {"type":"message_stop"}"#,
        ])
        let provider = AnthropicProvider(key: "sk-ant-test", session: MockModelAPI.session)
        let log = EventLog()
        let reply = try await provider.send(sampleRequest(.claudeOpus)) { log.add($0) }

        #expect(reply.message.text == "On it.")
        #expect(reply.message.toolCalls.map(\.name) == ["write_file"])
        #expect(reply.message.toolCalls[0].parsedArguments?["path"]?.string == "App.tsx")
        #expect(reply.stop == .toolUse)
        #expect(reply.usage == Usage(input: 50, output: 120, cacheRead: 9_000, cacheWrite: 300))
        // $4 in, $20 out, $0.20 cache read, $5 cache write, per million.
        let cost = try #require(reply.usage.cost(ModelPreset.claudeOpus.prices))
        #expect(abs(cost - (50 * 4 + 120 * 20 + 9_000 * 0.2 + 300 * 5) / 1_000_000) < 1e-12)
        // The model's own blocks are kept, to replay unchanged.
        let native = try #require(reply.message.native?.content.array)
        #expect(native.map { $0["type"]?.string ?? "" } == ["thinking", "text", "tool_use"])
        #expect(native[0]["signature"]?.string == "sig==")
        #expect(native[2]["input"]?["path"]?.string == "App.tsx")

        let sent = try #require(MockModelAPI.recorded.first)
        #expect(sent.url.absoluteString == "https://api.anthropic.com/v1/messages")
        #expect(sent.headers["x-api-key"] == "sk-ant-test")
        #expect(sent.headers["anthropic-version"] == AnthropicProvider.apiVersion)
        #expect(sent.headers["anthropic-beta"] == AnthropicProvider.fallbackBeta)
        let body = sent.body
        #expect(body["model"]?.string == "claude-opus-5-6")
        #expect(body["fallbacks"]?.string == "default")
        #expect(body["output_config"]?["effort"]?.string == "medium")
        #expect(body["cache_control"]?["type"]?.string == "ephemeral")
        #expect(body["system"]?[0]?["cache_control"] != nil)
        #expect(body["temperature"] == nil)
        #expect(body["tools"]?[0]?["eager_input_streaming"]?.bool == true)
        let messages = try #require(body["messages"]?.array)
        // user, assistant (text + tool_use), user (both tool results in one turn).
        #expect(messages.map { $0["role"]?.string ?? "" } == ["user", "assistant", "user"])
        #expect(messages[1]["content"]?[1]?["type"]?.string == "tool_use")
        let results = try #require(messages[2]["content"]?.array)
        #expect(results.count == 2)
        #expect(results[0]["tool_use_id"]?.string == "call_1")
        #expect(results[0]["content"]?[1]?["type"]?.string == "image")
        #expect(results[1]["is_error"]?.bool == true)

        // Replaying the reply sends its native blocks back as they came.
        var next = sampleRequest(.claudeOpus)
        next.messages = [.user("hi"), reply.message]
        let replayed = AnthropicProvider.body(next)["messages"]?[1]?["content"]
        #expect(replayed == .array(native))
    }

    @Test func anthropicRefusalsErrorsAndNoKey() async throws {
        MockModelAPI.reset(events: [
            #"data: {"type":"message_start","message":{"usage":{"input_tokens":10,"output_tokens":0}}}"#,
            #"data: {"type":"message_delta","delta":{"stop_reason":"refusal","stop_details":{"explanation":"Can't help with that."}},"usage":{"output_tokens":3}}"#,
            #"data: {"type":"message_stop"}"#,
        ])
        let provider = AnthropicProvider(key: "k", session: MockModelAPI.session)
        let reply = try await provider.send(sampleRequest(.claudeHaiku)) { _ in }
        #expect(reply.stop == .refusal("Can't help with that."))
        // Haiku: no fallback header or parameter.
        #expect(MockModelAPI.recorded.first?.headers["anthropic-beta"] == nil)
        #expect(MockModelAPI.recorded.first?.body["fallbacks"] == nil)

        MockModelAPI.reset(events: [#"data: {"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}"#])
        await #expect(throws: ProviderError.http(status: 529, message: "Overloaded")) {
            try await provider.send(sampleRequest(.claudeHaiku)) { _ in }
        }

        let keyless = AnthropicProvider(key: nil, session: MockModelAPI.session)
        await #expect(throws: ProviderError.missingKey("Anthropic")) {
            try await keyless.send(sampleRequest(.claudeHaiku)) { _ in }
        }
    }

    /// A pasted key is checked with a free request, and what came back is put plainly.
    @Test func checksKeys() throws {
        let anthropic = try #require(KeyCheck.request("k", for: .anthropic))
        #expect(anthropic.url?.absoluteString == "https://api.anthropic.com/v1/models")
        #expect(anthropic.value(forHTTPHeaderField: "x-api-key") == "k" && anthropic.value(forHTTPHeaderField: "anthropic-version") != nil)
        #expect(try #require(KeyCheck.request("k", for: .openRouter)).url?.absoluteString == "https://openrouter.ai/api/v1/key")
        #expect(KeyCheck.request("k", for: .custom(baseURL: URL(string: "http://localhost:11434/v1")!)) == nil)
        #expect(KeyCheck.interpret(status: 200, data: Data(), provider: .openRouter) == .works)
        #expect(KeyCheck.interpret(status: 401, data: Data(), provider: .anthropic) == .rejected)
        #expect(KeyCheck.interpret(status: 400, data: Data(), provider: .gemini) == .rejected)
        if case .unknown = KeyCheck.interpret(status: 503, data: Data(), provider: .openAI) {} else { Issue.record("a server error isn't a bad key") }
        #expect(KeyCheck.hasCredit(Data(#"{"data":{"total_credits":10,"total_usage":1.5}}"#.utf8)))
        #expect(!KeyCheck.hasCredit(Data(#"{"data":{"total_credits":0,"total_usage":0}}"#.utf8)))
    }

    @Test func claudeThroughOpenRouter() {
        #expect(ModelPreset.claudeOpus.onOpenRouter.id == "anthropic/claude-opus-5.6")
        #expect(ModelPreset.claudeHaiku.onOpenRouter.id == "anthropic/claude-haiku-5.5")
    }
}
