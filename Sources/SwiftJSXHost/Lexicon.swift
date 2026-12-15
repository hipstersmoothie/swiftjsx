import Foundation

/// An atproto lexicon document (`{ "lexicon": 1, "id": "…", "defs": { … } }`), kept as
/// JSON. Enough of the spec to validate records and generate TypeScript for them:
/// object, string (formats, lengths, enums), integer, boolean, array, ref, union,
/// unknown, blob, bytes, cid-link, token, record.
public struct LexiconDoc: @unchecked Sendable {
    public let id: String
    public let defs: [String: [String: Any]]
    /// The document as JSON (for caching).
    public let json: Data

    public init(json: Data) throws {
        guard let object = try JSONSerialization.jsonObject(with: json) as? [String: Any],
              let id = object["id"] as? String, let defs = object["defs"] as? [String: Any] else {
            throw LexiconError.invalid("not a lexicon document (needs \"id\" and \"defs\")")
        }
        guard Lexicon.isNSID(id) else { throw LexiconError.invalid("\"\(id)\" isn't an NSID") }
        self.id = id
        self.defs = defs.compactMapValues { $0 as? [String: Any] }
        self.json = json
    }

    /// The record's schema (`defs.main.record`), if `main` is a record.
    public var recordObject: [String: Any]? {
        guard let main = defs["main"], main["type"] as? String == "record" else { return nil }
        return main["record"] as? [String: Any]
    }

    public var description: String? { defs["main"]?["description"] as? String }
}

public enum LexiconError: Error, CustomStringConvertible, Sendable {
    case invalid(String)
    case notFound(String)

    public var description: String {
        switch self {
        case .invalid(let message): message
        case .notFound(let nsid): "Couldn't find the lexicon \(nsid)."
        }
    }
}

/// Lexicon validation and TypeScript generation over a set of documents.
public struct Lexicon: @unchecked Sendable {
    /// Documents by NSID.
    public var docs: [String: LexiconDoc]

    public init(_ docs: [LexiconDoc] = []) {
        self.docs = Dictionary(docs.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }

    public static func isNSID(_ text: String) -> Bool {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 3, text.count <= 317 else { return false }
        return parts.allSatisfy { part in
            !part.isEmpty && part.count <= 63 && part.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) && $0.isASCII || $0 == "-" }
        } && parts.last!.first!.isLetter
    }

    // MARK: Refs

    /// The def a ref points to: "#foo" (in `base`), "nsid#foo", or "nsid" (its main).
    func resolve(_ ref: String, in base: String) -> (doc: String, name: String, def: [String: Any])? {
        let (nsid, name): (String, String)
        if ref.hasPrefix("#") { (nsid, name) = (base, String(ref.dropFirst())) }
        else if let hash = ref.firstIndex(of: "#") { (nsid, name) = (String(ref[..<hash]), String(ref[ref.index(after: hash)...])) }
        else { (nsid, name) = (ref, "main") }
        guard let def = docs[nsid]?.defs[name] else { return nil }
        return (nsid, name, def)
    }

    /// The NSIDs a document refers to that aren't loaded (to fetch them too).
    public func missingRefs() -> Set<String> {
        var missing = Set<String>()
        func walk(_ value: Any) {
            if let dict = value as? [String: Any] {
                if let ref = dict["ref"] as? String { note(ref) }
                for ref in dict["refs"] as? [String] ?? [] { note(ref) }
                dict.values.forEach(walk)
            } else if let array = value as? [Any] { array.forEach(walk) }
        }
        func note(_ ref: String) {
            guard !ref.hasPrefix("#") else { return }
            let nsid = ref.split(separator: "#").first.map(String.init) ?? ref
            if docs[nsid] == nil { missing.insert(nsid) }
        }
        for doc in docs.values { walk(doc.defs) }
        return missing
    }

    // MARK: Validation

    /// Checks a record against `nsid`'s record schema. Returns problems, as
    /// "value.title: must be a string" (empty: valid).
    public func validateRecord(_ value: Any, nsid: String) -> [String] {
        guard let doc = docs[nsid] else { return ["the lexicon \(nsid) isn't loaded"] }
        guard let object = doc.recordObject else { return ["\(nsid) isn't a record type"] }
        var problems: [String] = []
        validate(value, object, base: nsid, path: "value", into: &problems)
        return problems
    }

    /// Checks `value` against a schema (an object def and the like) whose refs resolve in `base`.
    public func validate(_ value: Any, schema: [String: Any], base: String, path: String = "value") -> [String] {
        var problems: [String] = []
        validate(value, schema, base: base, path: path, into: &problems)
        return problems
    }

    private func validate(_ value: Any, _ schema: [String: Any], base: String, path: String, into problems: inout [String], depth: Int = 0) {
        guard depth < 32 else { return problems.append("\(path): nested too deeply") }
        let type = schema["type"] as? String ?? ""
        func fail(_ message: String) { problems.append("\(path): \(message)") }
        switch type {
        case "object", "params":
            guard let object = value as? [String: Any] else { return fail("must be an object") }
            let properties = schema["properties"] as? [String: Any] ?? [:]
            let nullable = Set(schema["nullable"] as? [String] ?? [])
            for key in schema["required"] as? [String] ?? [] where object[key] == nil {
                problems.append("\(path).\(key): is required")
            }
            for (key, item) in object {
                guard let property = properties[key] as? [String: Any] else { continue } // extra fields are allowed
                if item is NSNull {
                    if !nullable.contains(key) { problems.append("\(path).\(key): can't be null") }
                    continue
                }
                validate(item, property, base: base, path: "\(path).\(key)", into: &problems, depth: depth + 1)
            }
        case "string":
            guard let string = value as? String else { return fail("must be a string") }
            let utf8 = string.utf8.count
            if let max = (schema["maxLength"] as? NSNumber)?.intValue, utf8 > max { fail("is longer than \(max) bytes") }
            if let min = (schema["minLength"] as? NSNumber)?.intValue, utf8 < min { fail("is shorter than \(min) bytes") }
            if let max = (schema["maxGraphemes"] as? NSNumber)?.intValue, string.count > max { fail("is longer than \(max) characters") }
            if let min = (schema["minGraphemes"] as? NSNumber)?.intValue, string.count < min { fail("is shorter than \(min) characters") }
            if let options = schema["enum"] as? [String], !options.contains(string) {
                fail("must be one of \(options.map { "\"\($0)\"" }.joined(separator: ", "))")
            }
            if let constant = schema["const"] as? String, constant != string { fail("must be \"\(constant)\"") }
            if let format = schema["format"] as? String, let problem = Self.checkFormat(string, format) { fail(problem) }
        case "integer":
            guard let number = value as? NSNumber, !(value is Bool), CFGetTypeID(number) != CFBooleanGetTypeID(),
                  number.doubleValue == number.doubleValue.rounded() else { return fail("must be an integer") }
            if let min = (schema["minimum"] as? NSNumber)?.intValue, number.intValue < min { fail("must be at least \(min)") }
            if let max = (schema["maximum"] as? NSNumber)?.intValue, number.intValue > max { fail("must be at most \(max)") }
            if let options = schema["enum"] as? [NSNumber], !options.map(\.intValue).contains(number.intValue) {
                fail("must be one of \(options.map(\.stringValue).joined(separator: ", "))")
            }
        case "boolean":
            guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return fail("must be true or false") }
        case "array":
            guard let array = value as? [Any] else { return fail("must be an array") }
            if let max = (schema["maxLength"] as? NSNumber)?.intValue, array.count > max { fail("has more than \(max) items") }
            if let min = (schema["minLength"] as? NSNumber)?.intValue, array.count < min { fail("has fewer than \(min) items") }
            if let items = schema["items"] as? [String: Any] {
                for (index, item) in array.enumerated() {
                    validate(item, items, base: base, path: "\(path)[\(index)]", into: &problems, depth: depth + 1)
                }
            }
        case "ref":
            guard let ref = schema["ref"] as? String, let target = resolve(ref, in: base) else {
                return // unknown refs aren't checked (the lexicon wasn't loaded)
            }
            var def = target.def
            if def["type"] as? String == "record" { def = def["record"] as? [String: Any] ?? [:] }
            if def["type"] as? String == "token" {
                let name = target.name == "main" ? target.doc : "\(target.doc)#\(target.name)"
                if value as? String != name { fail("must be \"\(name)\"") }
                return
            }
            validate(value, def, base: target.doc, path: path, into: &problems, depth: depth + 1)
        case "union":
            guard let object = value as? [String: Any] else { return fail("must be an object with a $type") }
            guard let kind = object["$type"] as? String else { return fail("needs a \"$type\"") }
            let refs = schema["refs"] as? [String] ?? []
            let names = refs.map { ref in ref.hasPrefix("#") ? base + ref : ref }
            let normalized = kind.hasSuffix("#main") ? String(kind.dropLast(5)) : kind
            if let index = names.firstIndex(of: normalized) ?? names.firstIndex(of: normalized + "#main") {
                if let target = resolve(refs[index], in: base) {
                    validate(value, target.def, base: target.doc, path: path, into: &problems, depth: depth + 1)
                }
            } else if schema["closed"] as? Bool == true {
                fail("$type must be one of \(names.joined(separator: ", "))")
            }
        case "blob":
            guard let object = value as? [String: Any], object["$type"] as? String == "blob" || object["cid"] != nil else {
                return fail("must be a blob")
            }
        case "cid-link":
            guard let object = value as? [String: Any], object["$link"] is String else { return fail("must be a {\"$link\": cid}") }
        case "bytes":
            guard let object = value as? [String: Any], object["$bytes"] is String else { return fail("must be {\"$bytes\": base64}") }
        case "unknown":
            guard value is [String: Any] else { return fail("must be an object") }
        case "token":
            break
        default:
            break
        }
    }

    static func checkFormat(_ string: String, _ format: String) -> String? {
        switch format {
        case "datetime":
            return Self.parseDate(string) == nil ? "must be a datetime like \"2026-12-15T09:30:00.000Z\" (new Date().toISOString())" : nil
        case "uri":
            return string.contains(":") && URL(string: string) != nil ? nil : "must be a URI"
        case "at-uri":
            return string.hasPrefix("at://") ? nil : "must be an at:// URI"
        case "did":
            return string.hasPrefix("did:") && string.split(separator: ":").count >= 3 ? nil : "must be a DID"
        case "handle":
            return string.contains(".") && !string.contains(" ") ? nil : "must be a handle"
        case "at-identifier":
            return string.hasPrefix("did:") || string.contains(".") ? nil : "must be a DID or handle"
        case "nsid":
            return isNSID(string) ? nil : "must be an NSID"
        case "language":
            return string.isEmpty || string.count > 64 ? "must be a language tag like \"en\"" : nil
        case "tid", "record-key":
            return DataIDs.isRecordKey(string) ? nil : "must be a record key"
        default:
            return nil
        }
    }

    nonisolated(unsafe) private static let isoFormatters: [ISO8601DateFormatter] = {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return [fractional, plain]
    }()
    private static let formatterLock = NSLock()

    static func parseDate(_ string: String) -> Date? {
        formatterLock.withLock { isoFormatters.lazy.compactMap { $0.date(from: string) }.first }
    }

    // MARK: TypeScript

    /// The TypeScript name for a def: `community.lexicon.calendar.event` → `CommunityLexiconCalendarEvent`,
    /// its `#mode` def → `CommunityLexiconCalendarEventMode`.
    public static func typeName(_ nsid: String, _ def: String = "main") -> String {
        let base = nsid.split(separator: ".").map { pascal(String($0)) }.joined()
        return def == "main" ? base : base + pascal(def)
    }

    static func pascal(_ text: String) -> String {
        text.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined()
    }

    /// Type declarations for every def in the loaded documents (each lexicon's
    /// record type, and the objects, tokens and unions it uses).
    public func typeScript() -> String {
        let all = docs.keys.sorted().flatMap { nsid in docs[nsid]!.defs.keys.sorted().map { (nsid, $0) } }
        return typeScript(defs: all)
    }

    /// Declarations for `roots` (nsid, def name) and the defs they refer to,
    /// leaving out the documents in `excluding`.
    public func typeScript(reachableFrom roots: [(String, String)], excluding: Set<String> = []) -> String {
        var seen = Set<String>(), order: [(String, String)] = [], queue = roots
        while !queue.isEmpty {
            let (nsid, name) = queue.removeFirst()
            guard seen.insert("\(nsid)#\(name)").inserted, let def = docs[nsid]?.defs[name] else { continue }
            if !excluding.contains(nsid) { order.append((nsid, name)) }
            func walk(_ value: Any) {
                if let dict = value as? [String: Any] {
                    if let ref = dict["ref"] as? String, let target = resolve(ref, in: nsid) { queue.append((target.doc, target.name)) }
                    for ref in dict["refs"] as? [String] ?? [] { if let target = resolve(ref, in: nsid) { queue.append((target.doc, target.name)) } }
                    dict.values.forEach(walk)
                } else if let array = value as? [Any] { array.forEach(walk) }
            }
            walk(def)
        }
        return typeScript(defs: order.sorted { ($0.0, $0.1) < ($1.0, $1.1) })
    }

    func typeScript(defs list: [(String, String)]) -> String {
        var out: [String] = []
        for (nsid, name) in list {
            do {
                guard let def = docs[nsid]?.defs[name] else { continue }
                let typeName = Self.typeName(nsid, name)
                let fullName = name == "main" ? nsid : "\(nsid)#\(name)"
                let description = (def["description"] as? String).map { "/** \($0.replacingOccurrences(of: "*/", with: "*\\/")) */\n" } ?? ""
                switch def["type"] as? String {
                case "record":
                    let object = def["record"] as? [String: Any] ?? [:]
                    out.append("\(description)export interface \(typeName) \(objectType(object, base: nsid, typeTag: fullName, indent: ""))")
                case "object":
                    out.append("\(description)export interface \(typeName) \(objectType(def, base: nsid, typeTag: fullName, indent: ""))")
                case "token":
                    out.append("\(description)export type \(typeName) = \(String(reflecting: fullName));")
                case "string", "integer", "boolean", "array", "union", "unknown", "blob", "ref", "cid-link", "bytes":
                    out.append("\(description)export type \(typeName) = \(tsType(def, base: nsid, indent: ""));")
                default:
                    continue
                }
            }
        }
        return out.joined(separator: "\n\n")
    }

    /// `{ ... }` for an object def. `typeTag` adds an optional `$type`.
    func objectType(_ object: [String: Any], base: String, typeTag: String?, indent: String) -> String {
        let properties = object["properties"] as? [String: Any] ?? [:]
        let required = Set(object["required"] as? [String] ?? [])
        let nullable = Set(object["nullable"] as? [String] ?? [])
        var lines: [String] = []
        if let typeTag { lines.append("\(indent)  $type?: \(String(reflecting: typeTag));") }
        for key in properties.keys.sorted() {
            guard let property = properties[key] as? [String: Any] else { continue }
            if let description = property["description"] as? String {
                lines.append("\(indent)  /** \(description.replacingOccurrences(of: "*/", with: "*\\/")) */")
            }
            var type = tsType(property, base: base, indent: indent + "  ")
            if nullable.contains(key) { type += " | null" }
            let name = key.range(of: #"^[A-Za-z_$][A-Za-z0-9_$]*$"#, options: .regularExpression) != nil ? key : String(reflecting: key)
            lines.append("\(indent)  \(name)\(required.contains(key) ? "" : "?"): \(type);")
        }
        return "{\n" + lines.joined(separator: "\n") + "\n\(indent)}"
    }

    func tsType(_ schema: [String: Any], base: String, indent: String) -> String {
        switch schema["type"] as? String {
        case "string":
            if let options = schema["enum"] as? [String] { return options.map { String(reflecting: $0) }.joined(separator: " | ") }
            if let constant = schema["const"] as? String { return String(reflecting: constant) }
            if let known = schema["knownValues"] as? [String], !known.isEmpty {
                return "(" + known.map { String(reflecting: $0) }.joined(separator: " | ") + " | (string & {}))"
            }
            return "string"
        case "integer":
            if let options = schema["enum"] as? [NSNumber] { return options.map(\.stringValue).joined(separator: " | ") }
            return "number"
        case "boolean": return "boolean"
        case "array":
            let item = (schema["items"] as? [String: Any]).map { tsType($0, base: base, indent: indent) } ?? "unknown"
            return item.contains(" ") && !item.hasPrefix("{") ? "(\(item))[]" : "\(item)[]"
        case "object": return objectType(schema, base: base, typeTag: nil, indent: indent)
        case "ref": return refType(schema["ref"] as? String ?? "", base: base, tagged: false)
        case "union":
            let refs = (schema["refs"] as? [String] ?? []).map { refType($0, base: base, tagged: true) }
            let open = schema["closed"] as? Bool == true ? [] : ["{ $type: string; [key: string]: unknown }"]
            return refs.isEmpty && open.isEmpty ? "never" : (refs + open).joined(separator: " | ")
        case "blob": return "BlobRef"
        case "cid-link": return "{ $link: string }"
        case "bytes": return "{ $bytes: string }"
        case "unknown": return "{ [key: string]: unknown }"
        default: return "unknown"
        }
    }

    func refType(_ ref: String, base: String, tagged: Bool) -> String {
        let (nsid, name): (String, String)
        if ref.hasPrefix("#") { (nsid, name) = (base, String(ref.dropFirst())) }
        else if let hash = ref.firstIndex(of: "#") { (nsid, name) = (String(ref[..<hash]), String(ref[ref.index(after: hash)...])) }
        else { (nsid, name) = (ref, "main") }
        guard docs[nsid]?.defs[name] != nil else { return "{ [key: string]: unknown }" }
        let type = nsid == DataSchema.localNSID ? Self.pascal(name) : Self.typeName(nsid, name)
        let tag = name == "main" ? nsid : "\(nsid)#\(name)"
        return tagged ? "(\(type) & { $type: \(String(reflecting: tag)) })" : type
    }
}

/// Ids for records: TIDs (sortable by time, valid record keys) and the record-key check.
public enum DataIDs {
    private static let alphabet = Array("234567abcdefghijklmnopqrstuvwxyz")
    private static let lock = NSLock()
    nonisolated(unsafe) private static var last: UInt64 = 0
    private static let clock = UInt64.random(in: 0..<1024)

    /// A new TID: 13 characters, sorting in the order they were made.
    public static func tid(date: Date = Date()) -> String {
        let micros = lock.withLock { () -> UInt64 in
            var now = UInt64(date.timeIntervalSince1970 * 1_000_000)
            if now <= last { now = last + 1 }
            last = now
            return now
        }
        var value = (micros << 10) | clock
        var chars: [Character] = []
        for _ in 0..<13 {
            chars.append(alphabet[Int(value & 31)])
            value >>= 5
        }
        return String(chars.reversed())
    }

    /// Whether `key` is a valid record key (1–512 of A-Z a-z 0-9 . - _ : ~, not "." or "..").
    public static func isRecordKey(_ key: String) -> Bool {
        !key.isEmpty && key.count <= 512 && key != "." && key != ".."
            && key.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || ".-_:~".unicodeScalars.contains($0)) }
    }
}
