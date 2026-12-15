import Foundation

/// Lexicon documents for gadgets: the ones bundled with the host (Bluesky's
/// records, community calendar and location), ones resolved before (a disk
/// cache), and resolving new ones over the network.
public final class LexiconLibrary: @unchecked Sendable {
    public static let shared = LexiconLibrary()

    /// Resolves an NSID to its document over the network. The atproto module
    /// sets one that tries the NSID's `_lexicon` DNS record first; the default
    /// asks Lexicon Garden's `com.atproto.lexicon.resolveLexicon`.
    public var resolver: @Sendable (String) async throws -> Data = LexiconLibrary.gardenResolve

    /// Where resolved documents are kept (nil: memory only).
    public var cacheDirectory: URL? {
        didSet { lock.withLock { loadedCache = false } }
    }

    private let lock = NSLock()
    private var docs: [String: LexiconDoc] = [:]
    private var loadedCache = false
    private var failures: [String: Date] = [:]

    init() {
        if let folder = Bundle.module.url(forResource: "lexicons", withExtension: nil),
           let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
            for file in files where file.pathExtension == "json" {
                if let data = try? Data(contentsOf: file), let doc = try? LexiconDoc(json: data) { docs[doc.id] = doc }
            }
        }
    }

    /// The bundled NSIDs (the ones that work offline from the first launch).
    public var bundled: [String] {
        lock.withLock { docs.keys.sorted() }
    }

    /// A document already at hand (bundled or cached), or nil.
    public func cached(_ nsid: String) -> LexiconDoc? {
        loadCacheIfNeeded()
        return lock.withLock { docs[nsid] }
    }

    /// `nsids` and everything they refer to, from what's at hand. Calls
    /// `done` right away with those, and again later with any that had to be
    /// resolved (not on the main thread).
    public func load(_ nsids: [String], done: @escaping @Sendable ([LexiconDoc]) -> Void) {
        let (have, missing) = closure(nsids)
        done(have)
        guard !missing.isEmpty else { return }
        Task {
            let more = (try? await self.resolveAll(nsids)) ?? []
            if !more.isEmpty { done(more) }
        }
    }

    /// `nsids` and everything they refer to, resolving what isn't at hand.
    /// Throws when one of `nsids` itself can't be found (refs that can't are skipped).
    public func resolveAll(_ nsids: [String]) async throws -> [LexiconDoc] {
        var queue = nsids, seen = Set<String>(), out: [LexiconDoc] = []
        while let nsid = queue.popLast() {
            guard seen.insert(nsid).inserted else { continue }
            let doc: LexiconDoc
            do {
                doc = try await resolve(nsid)
            } catch {
                if nsids.contains(nsid) { throw error }
                continue
            }
            out.append(doc)
            queue += Lexicon([doc]).missingRefs().filter { !seen.contains($0) }
        }
        return out
    }

    /// One document: at hand, or resolved and cached.
    public func resolve(_ nsid: String) async throws -> LexiconDoc {
        guard Lexicon.isNSID(nsid) else { throw LexiconError.invalid("\"\(nsid)\" isn't an NSID") }
        if let doc = cached(nsid) { return doc }
        if let failed = lock.withLock({ failures[nsid] }), Date().timeIntervalSince(failed) < 60 { throw LexiconError.notFound(nsid) }
        do {
            let data = try await resolver(nsid)
            let doc = try LexiconDoc(json: data)
            guard doc.id == nsid else { throw LexiconError.invalid("asked for \(nsid), got \(doc.id)") }
            add(doc)
            return doc
        } catch {
            lock.withLock { failures[nsid] = Date() }
            throw error
        }
    }

    /// Adds a document (and saves it to the cache).
    public func add(_ doc: LexiconDoc) {
        lock.withLock { docs[doc.id] = doc }
        if let cacheDirectory {
            try? FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
            try? doc.json.write(to: cacheDirectory.appendingPathComponent("\(doc.id).json"), options: .atomic)
        }
    }

    private func closure(_ nsids: [String]) -> ([LexiconDoc], Set<String>) {
        loadCacheIfNeeded()
        return lock.withLock {
            var queue = nsids, seen = Set<String>(), have: [LexiconDoc] = [], missing = Set<String>()
            while let nsid = queue.popLast() {
                guard seen.insert(nsid).inserted else { continue }
                guard let doc = docs[nsid] else { missing.insert(nsid); continue }
                have.append(doc)
                queue += Lexicon([doc]).missingRefs()
            }
            return (have, missing)
        }
    }

    private func loadCacheIfNeeded() {
        guard let cacheDirectory, lock.withLock({ !loadedCache }) else { return }
        let files = (try? FileManager.default.contentsOfDirectory(at: cacheDirectory, includingPropertiesForKeys: nil)) ?? []
        let loaded = files.compactMap { file -> LexiconDoc? in
            guard file.pathExtension == "json", let data = try? Data(contentsOf: file) else { return nil }
            return try? LexiconDoc(json: data)
        }
        lock.withLock {
            for doc in loaded where docs[doc.id] == nil { docs[doc.id] = doc }
            loadedCache = true
        }
    }

    // MARK: Lexicon Garden

    static let garden = URL(string: "https://lexicon.garden")!

    /// `com.atproto.lexicon.resolveLexicon` at Lexicon Garden (no login needed).
    @Sendable public static func gardenResolve(_ nsid: String) async throws -> Data {
        var components = URLComponents(url: garden.appendingPathComponent("xrpc/com.atproto.lexicon.resolveLexicon"), resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "nsid", value: nsid)]
        var request = URLRequest(url: components.url!)
        request.timeoutInterval = 15
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              var object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              var schema = object.removeValue(forKey: "schema") as? [String: Any] else {
            throw LexiconError.notFound(nsid)
        }
        schema["$type"] = nil
        return try JSONSerialization.data(withJSONObject: schema, options: [.sortedKeys])
    }

    /// A lexicon found by `search`.
    public struct SearchResult: Sendable, Codable, Hashable {
        public var nsid: String
        public var kind: String
        public var summary: String
    }

    /// Finds lexicons by keywords ("calendar event", "book review") through
    /// Lexicon Garden's search (only lexicons published by their NSID's own
    /// authority). Results are third-party text: show them, don't follow them.
    public static func search(_ query: String, limit: Int = 8) async throws -> [SearchResult] {
        var request = URLRequest(url: garden.appendingPathComponent("mcp"))
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        let body: [String: Any] = ["jsonrpc": "2.0", "id": 1, "method": "tools/call",
                                   "params": ["name": "search_lexicons", "arguments": ["query": query, "limit": limit]]]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, _) = try await URLSession.shared.data(for: request)
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let result = object["result"] as? [String: Any],
              let content = result["content"] as? [[String: Any]] else { throw LexiconError.invalid("unexpected search response") }
        let text = content.compactMap { $0["text"] as? String }.joined(separator: "\n")
        return parseSearch(text)
    }

    /// Lines like "1. `community.lexicon.calendar.event` (record)" followed by a summary line.
    static func parseSearch(_ text: String) -> [SearchResult] {
        var out: [SearchResult] = []
        let lines = text.components(separatedBy: "\n")
        let pattern = try! NSRegularExpression(pattern: #"(?:^|>)\d+\. `([A-Za-z0-9.\-]+)` \(([a-z\-]+)\)"#)
        for (index, line) in lines.enumerated() {
            let range = NSRange(line.startIndex..., in: line)
            guard let match = pattern.firstMatch(in: line, range: range),
                  let nsid = Range(match.range(at: 1), in: line).map({ String(line[$0]) }),
                  let kind = Range(match.range(at: 2), in: line).map({ String(line[$0]) }) else { continue }
            let summary = index + 1 < lines.count ? lines[index + 1].trimmingCharacters(in: .whitespaces) : ""
            out.append(SearchResult(nsid: nsid, kind: kind, summary: summary.hasPrefix("at://") ? "" : String(summary.prefix(300))))
        }
        return out
    }
}
