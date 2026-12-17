import Foundation

/// Tool calls as tagged blocks in the reply, for models without reliable
/// native tool calling. Wraps a provider: the tools are described in the
/// system prompt instead of sent, tool calls are parsed out of the reply
/// text, and tool results go back as user messages.
///
/// ```
/// <tool name="write_file" path="App.tsx">
/// …the file, as is…
/// </tool>
/// <tool name="read_file">{"path": "store.ts"}</tool>
/// ```
///
/// Attributes are arguments; the body is either a JSON object of arguments
/// or, for a tool with a `content` parameter, the raw content (no escaping
/// to get wrong).
public struct TextToolProvider: ModelProvider {
    let base: ModelProvider

    public init(wrapping base: ModelProvider) {
        self.base = base
    }

    public func send(_ request: ModelRequest, onEvent: @escaping @Sendable (StreamEvent) -> Void) async throws -> ModelReply {
        var plain = request
        plain.tools = []
        plain.system = request.system + "\n\n" + Self.instructions(request.tools)
        plain.messages = request.messages.map(Self.asText)
        var reply = try await base.send(plain, onEvent: onEvent)
        let calls = Self.parse(reply.message.text, tools: request.tools).calls
        // The tagged blocks stay in the history as the model wrote them.
        reply.message.toolCalls = calls
        reply.message.native = nil
        if !calls.isEmpty, reply.stop == .endTurn { reply.stop = .toolUse }
        return reply
    }

    /// How to call tools, with each tool's parameters.
    static func instructions(_ tools: [ToolSpec]) -> String {
        var lines = ["""
        # Calling tools

        Call a tool by writing a block like this in your reply (several blocks are fine; they run in order):

        <tool name="TOOL_NAME" param="value">
        {"other_param": "value"}
        </tool>

        - Simple string parameters can be attributes; the rest go in a JSON object as the body.
        - For write_file, put the file's full content as the body, exactly as it should be saved (no JSON, no escaping, no markdown fences):

        <tool name="write_file" path="App.tsx">
        import { Text } from "swiftjsx";
        export default function App() { return <Text>Hi</Text>; }
        </tool>

        After your blocks, stop and wait: the results come back in the next message as <tool_result> blocks. When you're done, reply without any tool block.

        ## Tools
        """]
        for tool in tools {
            var params: [String] = []
            let required = Set(tool.parameters["required"]?.array?.compactMap(\.string) ?? [])
            for (name, schema) in (tool.parameters["properties"]?.object ?? [:]).sorted(by: { $0.key < $1.key }) {
                let type = schema["type"]?.string ?? "any"
                let note = schema["description"]?.string.map { ": \($0)" } ?? ""
                params.append("  - \(name) (\(type)\(required.contains(name) ? "" : ", optional"))\(note)")
            }
            lines.append("\n### \(tool.name)\n\(tool.description)" + (params.isEmpty ? "" : "\n" + params.joined(separator: "\n")))
        }
        return lines.joined(separator: "\n")
    }

    /// Tool messages become user messages; assistant tool calls stay as the text the model wrote.
    static func asText(_ message: ChatMessage) -> ChatMessage {
        switch message.role {
        case .tool:
            let status = message.isError ? " error=\"true\"" : ""
            return ChatMessage(role: .user, text: "<tool_result name=\"\(message.toolName ?? "")\"\(status)>\n\(message.text)\n</tool_result>", images: message.images)
        case .assistant:
            var plain = message
            plain.toolCalls = []
            plain.native = nil
            return plain
        case .user:
            return message
        }
    }

    /// The text of a reply still being written, as `parse` will show it once it's done: so
    /// the chat's bubble doesn't fill with a file's code and then collapse. A block is hidden
    /// from its tag on, before it closes or its tag is even finished, and so is what may be
    /// the start of one at the very end ("<to").
    public static func visibleWhileWriting(_ text: String) -> String {
        var shown = ""
        var rest = Substring(text)
        while let open = rest.range(of: "<tool") {
            let after = rest[open.upperBound...]
            // A tag is "<tool" then a space (as `parse` reads it), or it may be when more comes.
            guard after.first.map(\.isWhitespace) ?? true else {
                shown += rest[..<open.upperBound]
                rest = after
                continue
            }
            shown += rest[..<open.lowerBound]
            guard let close = after.range(of: "</tool>") else { rest = ""; break }
            rest = after[close.upperBound...]
        }
        if let start = rest.lastIndex(of: "<"), "<tool".hasPrefix(rest[start...]) { rest = rest[..<start] }
        shown += rest
        return shown.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The text outside tool blocks, and the calls in it. Lenient: unclosed
    /// blocks run to the end, unknown attributes are kept, and a body that
    /// isn't JSON is the `content` argument when the tool has one.
    public static func parse(_ text: String, tools: [ToolSpec]) -> (text: String, calls: [ToolCall]) {
        var calls: [ToolCall] = []
        var outside = ""
        var rest = Substring(text)
        let open = try! Regex(#"<tool\s+([^>]*?)>"#)
        while let match = rest.firstMatch(of: open) {
            outside += rest[rest.startIndex..<match.range.lowerBound]
            let attributes = Self.attributes(String(match.output[1].substring ?? ""))
            let afterOpen = rest[match.range.upperBound...]
            let body: Substring
            if let close = afterOpen.range(of: "</tool>") {
                body = afterOpen[afterOpen.startIndex..<close.lowerBound]
                rest = afterOpen[close.upperBound...]
            } else {
                body = afterOpen
                rest = ""
            }
            guard let name = attributes["name"] else { continue }
            var arguments: [String: JSON] = attributes.filter { $0.key != "name" }.mapValues(JSON.string)
            let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
            let spec = tools.first { $0.name == name }
            let takesContent = spec?.parameters["properties"]?["content"] != nil
            if trimmed.hasPrefix("{"), let json = JSON.parse(trimmed)?.object, !(takesContent && json["content"] == nil && arguments["path"] != nil) {
                arguments.merge(json) { _, new in new }
            } else if takesContent {
                arguments["content"] = .string(Self.stripFence(Self.trimOneNewline(String(body))))
            } else if !trimmed.isEmpty, let only = spec?.parameters["required"]?.array?.first?.string, arguments[only] == nil {
                arguments[only] = .string(trimmed)
            }
            calls.append(ToolCall(id: "text_\(calls.count + 1)_\(name)", name: name, arguments: JSON.object(arguments).text))
        }
        outside += rest
        return (outside.trimmingCharacters(in: .whitespacesAndNewlines), calls)
    }

    static func attributes(_ text: String) -> [String: String] {
        var out: [String: String] = [:]
        let pattern = try! Regex(#"([A-Za-z_][\w-]*)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+))"#)
        for match in text.matches(of: pattern) {
            let key = String(match.output[1].substring ?? "")
            let value = match.output[2].substring ?? match.output[3].substring ?? match.output[4].substring ?? ""
            out[key] = String(value)
        }
        return out
    }

    static func trimOneNewline(_ s: String) -> String {
        var s = Substring(s)
        if s.hasPrefix("\r\n") { s = s.dropFirst(2) } else if s.hasPrefix("\n") { s = s.dropFirst() }
        if s.hasSuffix("\n") { s = s.dropLast() }
        return String(s) + "\n"
    }

    /// Models wrap code in ``` fences even when told not to.
    static func stripFence(_ s: String) -> String {
        let lines = s.split(separator: "\n", omittingEmptySubsequences: false)
        guard let first = lines.first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }),
              first.trimmingCharacters(in: .whitespaces).hasPrefix("```") else { return s }
        var body = Array(lines.drop { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("```") }.dropFirst())
        while let last = body.last, last.trimmingCharacters(in: .whitespaces).isEmpty { body.removeLast() }
        if let last = body.last, last.trimmingCharacters(in: .whitespaces).hasPrefix("```") { body.removeLast() }
        return body.joined(separator: "\n") + "\n"
    }
}
