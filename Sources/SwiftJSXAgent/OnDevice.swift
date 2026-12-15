import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Apple's on-device model (Foundation Models) behind the neutral format: free, offline,
/// and small (8k tokens on iOS 27). Too small to build apps with (the reference alone is a
/// few thousand tokens), so it's offered as the helper model, for short jobs. Text only:
/// no tools, no images. The conversation is flattened into one prompt.
public struct OnDeviceProvider: ModelProvider {
    public init() {}

    /// "available", or why not: "unsupportedDevice", "turnedOff", "downloading", "unavailable".
    public static var availability: String {
        #if canImport(FoundationModels)
        if #available(iOS 26, macOS 26, *) {
            switch SystemLanguageModel.default.availability {
            case .available: return "available"
            case .unavailable(.deviceNotEligible): return "unsupportedDevice"
            case .unavailable(.appleIntelligenceNotEnabled): return "turnedOff"
            case .unavailable(.modelNotReady): return "downloading"
            case .unavailable: return "unavailable"
            }
        }
        #endif
        return "unsupportedDevice"
    }

    public static var isAvailable: Bool { availability == "available" }

    /// Why it can't run, for people.
    public static var unavailableReason: String {
        switch availability {
        case "turnedOff": "Apple Intelligence is turned off (Settings › Apple Intelligence & Siri)."
        case "downloading": "Apple Intelligence is still downloading its model."
        case "unsupportedDevice": "This device doesn't have Apple Intelligence."
        default: "The on-device model isn't available right now."
        }
    }

    /// The model's context, in tokens.
    public static var contextTokens: Int {
        #if canImport(FoundationModels)
        if #available(iOS 26, macOS 26, *) { return SystemLanguageModel.default.contextSize }
        #endif
        return 4_096
    }

    public func send(_ request: ModelRequest, onEvent: @escaping @Sendable (StreamEvent) -> Void) async throws -> ModelReply {
        guard Self.isAvailable else { throw ProviderError.unavailable(Self.unavailableReason) }
        #if canImport(FoundationModels)
        if #available(iOS 26, macOS 26, *) {
            let session = LanguageModelSession(instructions: request.system)
            var text = ""
            do {
                for try await snapshot in session.streamResponse(to: Self.prompt(request.messages)) {
                    let now = snapshot.content
                    if now.hasPrefix(text) { onEvent(.text(String(now.dropFirst(text.count)))) }
                    text = now
                }
            } catch let error as LanguageModelSession.GenerationError {
                switch error {
                case .guardrailViolation, .refusal: return ModelReply(message: ChatMessage(role: .assistant), usage: Usage(), stop: .refusal(nil))
                case .exceededContextWindowSize: throw ProviderError.badResponse("too long for the on-device model (\(Self.contextTokens) tokens)")
                case .rateLimited: throw ProviderError.http(status: 429, message: "The on-device model is busy")
                default: throw ProviderError.badResponse(error.localizedDescription)
                }
            }
            return ModelReply(message: ChatMessage(role: .assistant, text: text), usage: Usage(), stop: .endTurn)
        }
        #endif
        throw ProviderError.unavailable(Self.unavailableReason)
    }

    /// The conversation as one prompt (the last message is what to answer).
    static func prompt(_ messages: [ChatMessage]) -> String {
        guard messages.count > 1 else { return messages.last?.text ?? "" }
        var lines: [String] = []
        for message in messages.dropLast() {
            switch message.role {
            case .user: lines.append("Person: \(message.text)")
            case .assistant: lines.append("You: \(message.text)")
            case .tool: lines.append("Result: \(message.text)")
            }
        }
        return "Earlier:\n" + lines.joined(separator: "\n") + "\n\nNow:\n" + (messages.last?.text ?? "")
    }
}

extension ModelPreset {
    /// Apple's on-device model, for helper jobs (free).
    public static var onDevice: ModelPreset {
        ModelPreset(id: "apple-on-device", name: "Apple Intelligence (on this device)", provider: .onDevice,
                    contextTokens: OnDeviceProvider.contextTokens, maxOutputTokens: 1_000, vision: false,
                    nativeTools: false, prices: ModelPrices(input: 0, output: 0))
    }
}
