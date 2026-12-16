import Foundation

/// Gadgets taken down for everyone: a static file on gadg.at
/// (`site/public/blocklist.json`) that the host checks before it shows,
/// installs or opens a shared gadget. Entries are record CIDs (a version),
/// source blob CIDs (the same code under any name, remixes included) and
/// author DIDs. Until labelers exist for gadgets, this is the takedown path.
public struct GadgetBlocklist: Codable, Sendable, Equatable {
    public static let url = URL(string: "https://gadg.at/blocklist.json")!

    /// Record CIDs (`GadgetVersion.cid`).
    public var cids: Set<String>
    /// Source blob CIDs.
    public var sources: Set<String>
    /// Author DIDs: every gadget they published.
    public var authors: Set<String>

    public init(cids: Set<String> = [], sources: Set<String> = [], authors: Set<String> = []) {
        self.cids = cids
        self.sources = sources
        self.authors = authors
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        cids = try container.decodeIfPresent(Set<String>.self, forKey: .cids) ?? []
        sources = try container.decodeIfPresent(Set<String>.self, forKey: .sources) ?? []
        authors = try container.decodeIfPresent(Set<String>.self, forKey: .authors) ?? []
    }

    public var isEmpty: Bool { cids.isEmpty && sources.isEmpty && authors.isEmpty }

    /// Whether a gadget is taken down, from what's known about it.
    public func blocks(cid: String?, source: String?, author: String?) -> Bool {
        if let cid, cids.contains(cid) { return true }
        if let source, sources.contains(source) { return true }
        if let author, authors.contains(author) { return true }
        return false
    }

    public func blocks(_ gadget: RemoteGadget) -> Bool {
        blocks(cid: gadget.cid, source: gadget.sourceCID, author: gadget.link.repo)
    }

    /// An installed gadget, by the version it came from (and its source, if recorded).
    public func blocks(_ version: GadgetVersion, source: String?) -> Bool {
        blocks(cid: version.cid, source: source, author: Self.author(of: version.uri))
    }

    /// The writer of `at:space/…/<repo>/<collection>/<rkey>` (a gadget version), or the DID in `at://<did>/…`.
    static func author(of uri: String) -> String? {
        if let record = SpaceRecordURI(uri) { return record.repo }
        guard uri.hasPrefix("at://") else { return nil }
        return uri.dropFirst(5).split(separator: "/").first.map(String.init)
    }

    /// The list from `url`, cached in `cache`: fetched again once it's older than
    /// `maxAge`; on a network error, the cached copy (or an empty list) is kept.
    public static func load(cache: URL, from url: URL = url, maxAge: TimeInterval = 6 * 3600,
                            session: URLSession = .shared) async -> GadgetBlocklist {
        let cached = (try? Data(contentsOf: cache)).flatMap { try? JSONDecoder().decode(GadgetBlocklist.self, from: $0) }
        let modified = (try? cache.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        if let cached, let modified, Date().timeIntervalSince(modified) < maxAge { return cached }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        do {
            let (data, response) = try await session.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return cached ?? GadgetBlocklist() }
            let list = try JSONDecoder().decode(GadgetBlocklist.self, from: data)
            try? FileManager.default.createDirectory(at: cache.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: cache, options: .atomic)
            return list
        } catch {
            return cached ?? GadgetBlocklist()
        }
    }
}
