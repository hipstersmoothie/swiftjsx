import Foundation
import SwiftJSXHost

/// A stand-in model that plays a script through the real agent loop: for the
/// person's n-th message it makes step n's edits as tool calls, then replies
/// with the step's text. No network and no cost: for demos, screenshots and
/// UI tests of the agent's screens.
public struct DemoProvider: ModelProvider {
    struct Step: Sendable {
        let calls: [ToolCall]
        let reply: String
    }

    let steps: [Step]
    /// How long each reply takes.
    let pause: Duration

    public init(script: [ScriptStep], base: MiniAppManifest, pause: Duration = .milliseconds(400)) {
        self.pause = pause
        var manifest = base
        steps = script.enumerated().map { n, step in
            var calls: [ToolCall] = []
            for (i, edit) in step.edits.enumerated() {
                let id = "demo_\(n)_\(i)"
                switch edit {
                case .write(let path, let content):
                    calls.append(ToolCall(id: id, name: "write_file", arguments: JSON.object(["path": .string(path), "content": .string(content)]).text))
                case .delete(let path):
                    calls.append(ToolCall(id: id, name: "delete_file", arguments: JSON.object(["path": .string(path)]).text))
                case .manifest(let change):
                    // The change as set_manifest arguments: what differs after applying it.
                    var after = manifest
                    change(&after)
                    var args: [String: JSON] = [:]
                    if after.name != manifest.name { args["name"] = .string(after.name) }
                    if after.description != manifest.description, let d = after.description { args["description"] = .string(d) }
                    if after.icon.symbol != manifest.icon.symbol, let s = after.icon.symbol { args["icon_symbol"] = .string(s) }
                    if after.icon.color != manifest.icon.color, let c = after.icon.color { args["icon_color"] = .string(c) }
                    if after.permissions != manifest.permissions { args["permissions"] = .array(after.permissions.map { .string($0.rawValue) }) }
                    if after.network != manifest.network { args["network"] = .array(after.network.map(JSON.string)) }
                    manifest = after
                    calls.append(ToolCall(id: id, name: "set_manifest", arguments: JSON.object(args).text))
                }
            }
            return Step(calls: calls, reply: step.reply)
        }
    }

    public func send(_ request: ModelRequest, onEvent: @escaping @Sendable (StreamEvent) -> Void) async throws -> ModelReply {
        let index = request.messages.filter { $0.role == .user }.count - 1
        try await Task.sleep(for: pause)
        guard steps.indices.contains(index) else {
            return Self.reply("That's the end of the demo script.", onEvent)
        }
        let step = steps[index]
        if request.messages.last?.role == .user, !step.calls.isEmpty {
            step.calls.forEach { onEvent(.toolCall($0.name)) }
            return ModelReply(message: ChatMessage(role: .assistant, toolCalls: step.calls), usage: Usage(), stop: .toolUse)
        }
        return Self.reply(step.reply, onEvent)
    }

    static func reply(_ text: String, _ onEvent: @Sendable (StreamEvent) -> Void) -> ModelReply {
        onEvent(.text(text))
        return ModelReply(message: ChatMessage(role: .assistant, text: text), usage: Usage(), stop: .endTurn)
    }
}

extension ModelPreset {
    /// The demo "model" (`DemoProvider`).
    public static let demo = ModelPreset(id: "demo", name: "Demo script", provider: .custom(baseURL: URL(string: "http://localhost")!),
                                         contextTokens: 200_000, maxOutputTokens: 8_000, vision: true, nativeTools: true)
}
