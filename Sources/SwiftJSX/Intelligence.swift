import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Apple's on-device language model for gadgets: free, private, offline. It
/// needs iOS 26 on an Apple Intelligence phone with it turned on; elsewhere
/// `availability` says why not and gadgets show something else.
@MainActor
final class LanguageModels {
    /// A streamed snapshot for JS (`aiText`).
    var emit: (String, Any) -> Void = { _, _ in }
    private var sessions: [Int: AnyObject] = [:]
    private var tasks: [Int: Task<Void, Never>] = [:]

    struct ModelError: Error { var message: String }

    static func availability() -> String {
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

    static func unavailableMessage(_ availability: String) -> String {
        switch availability {
        case "turnedOff": "The on-device model needs Apple Intelligence: turn it on in Settings › Apple Intelligence & Siri"
        case "downloading": "The on-device model is still downloading: try again in a few minutes"
        default: "The on-device model needs an iPhone with Apple Intelligence (iPhone 15 Pro or later) on iOS 26"
        }
    }

    func close() {
        for task in tasks.values { task.cancel() }
        tasks = [:]
        sessions = [:]
    }

    func closeSession(_ id: Int) {
        sessions[id] = nil
    }

    func cancel(_ request: Int) {
        tasks.removeValue(forKey: request)?.cancel()
    }

    /// Generates text (streaming `aiText` snapshots when `stream`) or, with a
    /// `schema`, a JSON value. `session` keeps the conversation between calls.
    func generate(_ args: [String: Any], done: @escaping (Result<Any, ModelError>) -> Void) {
        let request = (args["request"] as? NSNumber)?.intValue ?? 0
        let availability = Self.availability()
        guard availability == "available" else { return done(.failure(.init(message: Self.unavailableMessage(availability)))) }
        #if canImport(FoundationModels)
        if #available(iOS 26, macOS 26, *) {
            let prompt = args["prompt"] as? String ?? ""
            guard !prompt.isEmpty else { return done(.failure(.init(message: "generate needs a prompt"))) }
            let sessionID = (args["session"] as? NSNumber)?.intValue
            let session: LanguageModelSession
            if let sessionID, let existing = sessions[sessionID] as? LanguageModelSession {
                session = existing
            } else {
                let instructions = args["instructions"] as? String
                session = instructions.map { LanguageModelSession(instructions: $0) } ?? LanguageModelSession()
                if let sessionID {
                    if sessions.count >= 8 { return done(.failure(.init(message: "Up to 8 chat sessions at once: close() the ones you're done with"))) }
                    sessions[sessionID] = session
                }
            }
            var options = GenerationOptions()
            if let temperature = (args["temperature"] as? NSNumber)?.doubleValue { options.temperature = min(max(temperature, 0), 2) }
            if let tokens = (args["maxTokens"] as? NSNumber)?.intValue { options.maximumResponseTokens = max(tokens, 1) }
            let schema: GenerationSchema?
            if let json = args["schema"] {
                do { schema = try SchemaConverter.schema(json) } catch {
                    return done(.failure(.init(message: (error as? ModelError)?.message ?? "\(error)")))
                }
            } else {
                schema = nil
            }
            let stream = args["stream"] as? Bool ?? false
            let sendable = UncheckedSendable(session)
            let task = Task { @MainActor [weak self] in
                let session = sendable.value
                do {
                    if let schema {
                        let response = try await session.respond(to: prompt, schema: schema, options: options)
                        let data = Data(response.content.jsonString.utf8)
                        done(.success((try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])) ?? NSNull()))
                    } else if stream {
                        var last = ""
                        for try await snapshot in session.streamResponse(to: prompt, options: options) {
                            last = snapshot.content
                            self?.emit("aiText", ["request": request, "text": last])
                        }
                        done(.success(last))
                    } else {
                        done(.success(try await session.respond(to: prompt, options: options).content))
                    }
                } catch is CancellationError {
                    done(.failure(.init(message: "Cancelled")))
                } catch {
                    done(.failure(.init(message: Self.describe(error))))
                }
                self?.tasks[request] = nil
            }
            tasks[request] = task
            return
        }
        #endif
        done(.failure(.init(message: Self.unavailableMessage("unsupportedDevice"))))
    }

    #if canImport(FoundationModels)
    @available(iOS 26, macOS 26, *)
    static func describe(_ error: Error) -> String {
        guard let error = error as? LanguageModelSession.GenerationError else { return error.localizedDescription }
        switch error {
        case .exceededContextWindowSize: return "The conversation is too long for the on-device model: start a new session (about 4,000 words fit)"
        case .guardrailViolation: return "The on-device model declined: the request or its answer touched a sensitive topic"
        case .unsupportedLanguageOrLocale: return "The on-device model doesn't support that language yet"
        case .assetsUnavailable: return LanguageModels.unavailableMessage("downloading")
        case .decodingFailure: return "The on-device model's answer didn't fit the schema: simplify it"
        case .rateLimited: return "The on-device model is busy (gadgets in the background are limited): try again"
        default: return error.localizedDescription
        }
    }
    #endif
}

#if canImport(FoundationModels)
/// A JSON Schema subset (object with properties/required, array with items,
/// string with enum, number, integer, boolean, and `description`s) as a
/// generation schema the model is constrained to.
@available(iOS 26, macOS 26, *)
enum SchemaConverter {
    static func schema(_ json: Any) throws -> GenerationSchema {
        var counter = 0
        return try GenerationSchema(root: dynamic(json, name: "Root", counter: &counter), dependencies: [])
    }

    static func dynamic(_ json: Any, name: String, counter: inout Int) throws -> DynamicGenerationSchema {
        guard let node = json as? [String: Any] else {
            throw LanguageModels.ModelError(message: "schema: each part is an object like { type: \"string\" }")
        }
        let description = node["description"] as? String
        if let choices = node["enum"] as? [String] {
            counter += 1
            return DynamicGenerationSchema(name: "\(name)\(counter)", description: description, anyOf: choices)
        }
        switch node["type"] as? String {
        case "object":
            let properties = node["properties"] as? [String: Any] ?? [:]
            let required = Set(node["required"] as? [String] ?? Array(properties.keys))
            // In the declared order where JS kept it (keys come sorted from the bridge otherwise).
            let order = (node["__order"] as? [String]) ?? properties.keys.sorted()
            counter += 1
            let typeName = "\(name)\(counter)"
            return DynamicGenerationSchema(name: typeName, description: description, properties: try order.compactMap { key in
                guard let property = properties[key] else { return nil }
                let schema = try dynamic(property, name: key.prefix(1).uppercased() + key.dropFirst(), counter: &counter)
                return .init(name: key, description: (property as? [String: Any])?["description"] as? String, schema: schema, isOptional: !required.contains(key))
            })
        case "array":
            guard let items = node["items"] else { throw LanguageModels.ModelError(message: "schema: an array needs items") }
            return DynamicGenerationSchema(arrayOf: try dynamic(items, name: name + "Item", counter: &counter),
                                           minimumElements: (node["minItems"] as? NSNumber)?.intValue,
                                           maximumElements: (node["maxItems"] as? NSNumber)?.intValue)
        case "string": return DynamicGenerationSchema(type: String.self)
        case "number": return DynamicGenerationSchema(type: Double.self)
        case "integer": return DynamicGenerationSchema(type: Int.self)
        case "boolean": return DynamicGenerationSchema(type: Bool.self)
        default:
            throw LanguageModels.ModelError(message: "schema: type is \"object\", \"array\", \"string\", \"number\", \"integer\" or \"boolean\" (or use enum: [...])")
        }
    }
}
#endif
