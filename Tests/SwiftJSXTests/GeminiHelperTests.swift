import Foundation
import Testing
@testable import SwiftJSXAgent

/// The native Gemini adapter (canned SSE through `MockModelAPI`, whose state is shared, so
/// these run in `ProviderTests`' serialized suite), the helper model's jobs, and Apple's
/// on-device model where this Mac has Apple Intelligence.
extension ProviderTests {
    @Test func geminiRequestAndStream() async throws {
        MockModelAPI.reset(events: [
            #"data: {"candidates":[{"content":{"role":"model","parts":[{"text":"On "}]}}]}"#,
            #"data: {"candidates":[{"content":{"role":"model","parts":[{"text":"it."}]}}]}"#,
            #"data: {"candidates":[{"content":{"role":"model","parts":[{"functionCall":{"id":"fc_1","name":"write_file","args":{"path":"App.tsx"}},"thoughtSignature":"sig=="}]}}]}"#,
            #"data: {"candidates":[{"content":{"role":"model","parts":[{"functionCall":{"name":"read_file","args":{}}}]},"finishReason":"STOP"}],"usageMetadata":{"promptTokenCount":9050,"cachedContentTokenCount":9000,"candidatesTokenCount":120,"thoughtsTokenCount":30}}"#,
        ])
        let provider = GeminiProvider(key: "AIza-test", session: MockModelAPI.session)
        let log = EventLog()
        let reply = try await provider.send(sampleRequest(.geminiHydrogen)) { log.add($0) }

        #expect(reply.message.text == "On it.")
        #expect(log.texts == ["On ", "it."])
        #expect(log.toolNames == ["write_file", "read_file"])
        #expect(reply.message.toolCalls.map(\.name) == ["write_file", "read_file"])
        #expect(reply.message.toolCalls[0].id == "fc_1")
        #expect(reply.message.toolCalls[0].parsedArguments?["path"]?.string == "App.tsx")
        #expect(reply.message.toolCalls[1].id.hasPrefix(GeminiProvider.localIDPrefix))
        #expect(reply.stop == .toolUse)
        // The cached part is inside promptTokenCount; thoughts are billed as output.
        #expect(reply.usage == Usage(input: 50, output: 150, cacheRead: 9_000))
        // Text pieces joined; the call and its signature kept whole, to replay.
        let native = try #require(reply.message.native?.content.array)
        #expect(native.count == 3)
        #expect(native[0]["text"]?.string == "On it.")
        #expect(native[1]["thoughtSignature"]?.string == "sig==")

        let sent = try #require(MockModelAPI.recorded.first)
        #expect(sent.url.absoluteString == "https://generativelanguage.googleapis.com/v1beta/models/gemini-4-hydrogen:streamGenerateContent?alt=sse")
        #expect(sent.headers["x-goog-api-key"] == "AIza-test")
        let body = sent.body
        #expect(body["systemInstruction"]?["parts"]?[0]?["text"]?.string == "You build apps.")
        #expect(body["generationConfig"]?["maxOutputTokens"]?.int == 64_000)
        #expect(body["tools"]?[0]?["functionDeclarations"]?[0]?["parametersJsonSchema"]?["type"]?.string == "object")
        let contents = try #require(body["contents"]?.array)
        #expect(contents.map { $0["role"]?.string ?? "" } == ["user", "model", "user"])
        #expect(contents[1]["parts"]?[1]?["functionCall"]?["id"]?.string == "call_1")
        let results = try #require(contents[2]["parts"]?.array)
        #expect(results.count == 2)
        #expect(results[0]["functionResponse"]?["name"]?.string == "write_file")
        #expect(results[0]["functionResponse"]?["response"]?["output"]?.string == "built, no errors")
        #expect(results[0]["functionResponse"]?["parts"]?[0]?["inlineData"]?["mimeType"]?.string == "image/png")
        #expect(results[1]["functionResponse"]?["response"]?["error"]?.string == "No such file")

        // Replaying sends the parts back as they came; results for calls without an id go without one.
        var next = sampleRequest(.geminiHydrogen)
        next.messages = [.user("hi"), reply.message,
                         .toolResult(reply.message.toolCalls[1], "contents")]
        let replayed = try #require(GeminiProvider.body(next)["contents"]?.array)
        #expect(replayed[1]["parts"] == .array(native))
        #expect(replayed[2]["parts"]?[0]?["functionResponse"]?["id"] == nil)
    }

    @Test func geminiSignaturesOnTheirOwnStickToTheirPart() {
        var parts: [[String: JSON]] = []
        GeminiProvider.merge(["text": "Done"], into: &parts)
        GeminiProvider.merge(["text": "."], into: &parts)
        GeminiProvider.merge(["text": "", "thoughtSignature": "s1"], into: &parts)
        GeminiProvider.merge(["text": " More."], into: &parts)
        #expect(parts.count == 2)
        #expect(parts[0]["text"]?.string == "Done." && parts[0]["thoughtSignature"]?.string == "s1")
        #expect(parts[1]["text"]?.string == " More.")
    }

    @Test func geminiRefusalsLimitsErrorsAndNoKey() async throws {
        let provider = GeminiProvider(key: "k", session: MockModelAPI.session)
        MockModelAPI.reset(events: [#"data: {"candidates":[{"finishReason":"SAFETY"}]}"#])
        #expect(try await provider.send(sampleRequest(.geminiFlash)) { _ in }.stop == .refusal("Gemini stopped (SAFETY)."))
        #expect(MockModelAPI.recorded.first?.body["generationConfig"]?["thinkingConfig"]?["thinkingLevel"]?.string == "LOW")

        MockModelAPI.reset(events: [#"data: {"promptFeedback":{"blockReason":"PROHIBITED_CONTENT"}}"#])
        #expect(try await provider.send(sampleRequest(.geminiFlash)) { _ in }.stop == .refusal("The prompt was blocked (PROHIBITED_CONTENT)."))

        MockModelAPI.reset(events: [#"data: {"candidates":[{"content":{"parts":[{"text":"long"}]},"finishReason":"MAX_TOKENS"}]}"#])
        #expect(try await provider.send(sampleRequest(.geminiFlash)) { _ in }.stop == .maxTokens)

        MockModelAPI.reset(events: [], status: 429, errorBody: #"{"error":{"code":429,"message":"Resource has been exhausted","status":"RESOURCE_EXHAUSTED"}}"#)
        await #expect(throws: ProviderError.http(status: 429, message: "Resource has been exhausted")) {
            try await provider.send(sampleRequest(.geminiFlash)) { _ in }
        }

        await #expect(throws: ProviderError.missingKey("Google Gemini")) {
            try await GeminiProvider(key: nil, session: MockModelAPI.session).send(sampleRequest(.geminiFlash)) { _ in }
        }
    }
}

/// Answers every request with the same text.
struct CannedProvider: ModelProvider {
    let text: String
    func send(_ request: ModelRequest, onEvent: @escaping @Sendable (StreamEvent) -> Void) async throws -> ModelReply {
        ModelReply(message: ChatMessage(role: .assistant, text: text), usage: Usage(input: 10, output: 5), stop: .endTurn)
    }
}

@Suite struct HelperTests {
    @Test func namesAppsAndKeepsToKnownIconsAndColors() async throws {
        let wrapped = "Sure!\n```json\n{\"name\": \"Water Log\", \"symbol\": \"drop.fill\", \"color\": \"Cyan\", \"description\": \"Counts the glasses of water you drink each day.\"}\n```"
        let helper = Helper(model: .claudeHaiku, provider: CannedProvider(text: wrapped))
        let (identity, usage) = try await helper.nameApp(for: "track my water")
        #expect(identity == AppIdentity(name: "Water Log", symbol: "drop.fill", color: "cyan", description: "Counts the glasses of water you drink each day."))
        #expect(usage.output == 5)

        let odd = Helper(model: .claudeHaiku, provider: CannedProvider(text: #"{"name":"Thing","symbol":"not.a.symbol","color":"chartreuse"}"#))
        let (fallback, _) = try await odd.nameApp(for: "x") { $0 != "not.a.symbol" }
        #expect(fallback.symbol == "sparkles" && fallback.color == "indigo" && fallback.description.isEmpty)

        await #expect(throws: ProviderError.self) {
            try await Helper(model: .claudeHaiku, provider: CannedProvider(text: "I can't")).nameApp(for: "x")
        }
    }

    @Test func suggestsAtMostThreeShortIdeas() async throws {
        let helper = Helper(model: .claudeHaiku, provider: CannedProvider(text:
            #"{"ideas": ["Add a dark mode.", "\"Save my best score\"", "", "Share results", "A fourth one"]}"#))
        let (ideas, _) = try await helper.suggestions(app: "Flap", description: nil, lastRequest: "make a game", lastReply: "Built it.")
        #expect(ideas == ["Add a dark mode", "Save my best score", "Share results"])
    }

    @Test func settingsPickTheHelper() {
        var settings = AgentSettings()
        #expect((settings.helper()?.model.id == "apple-on-device") == OnDeviceProvider.isAvailable)
        settings.helperSetting = .off
        #expect(settings.helper() == nil)
        settings.helperSetting = .model(.geminiFlash)
        #expect(settings.helper { _ in nil } == nil, "no key")
        #expect(settings.helper { _ in "k" }?.model.id == "gemini-3.8-flash")
        // Saved settings from before the helper existed still load.
        let old = try? JSONDecoder().decode(AgentSettings.self, from: Data(#"{"customBaseURL":"http://x"}"#.utf8))
        #expect(old?.helperSetting == nil)
    }

    /// Free and offline; skipped where this Mac has no Apple Intelligence.
    @Test(.enabled(if: OnDeviceProvider.isAvailable)) func theOnDeviceModelDoesTheJobs() async throws {
        let helper = Helper(model: .onDevice, provider: OnDeviceProvider())
        let (identity, _) = try await helper.nameApp(for: "Track how many glasses of water I drink each day, with a goal of 8")
        #expect(!identity.name.isEmpty && identity.name.count <= 30, "\(identity)")
        let (ideas, _) = try await helper.suggestions(app: identity.name, description: identity.description,
                                                      lastRequest: "track my water", lastReply: "Built a counter with a goal of 8.")
        #expect(!ideas.isEmpty, "\(ideas)")
        print("on-device helper: \(identity) \(ideas)")
    }
}
