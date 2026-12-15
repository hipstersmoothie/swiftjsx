import dnssd
import Foundation

/// A DID document: the parts a client needs.
public struct DIDDocument: Decodable, Sendable {
    public struct Service: Decodable, Sendable {
        public let id: String
        public let type: String
        public let serviceEndpoint: String
    }
    public struct VerificationMethod: Decodable, Sendable {
        public let id: String
        public let type: String?
        public let publicKeyMultibase: String?
    }

    public let id: String
    public let alsoKnownAs: [String]?
    public let service: [Service]?
    public let verificationMethod: [VerificationMethod]?

    /// The account's PDS (`#atproto_pds`).
    public var pds: URL? {
        service?.first { $0.id == "#atproto_pds" || $0.id == id + "#atproto_pds" }.flatMap { URL(string: $0.serviceEndpoint) }
    }

    /// The handle the document claims (`at://<handle>`), not yet checked against the handle's own record.
    public var handle: String? {
        alsoKnownAs?.first { $0.hasPrefix("at://") }.map { String($0.dropFirst(5)) }
    }
}

public enum IdentityError: Error, CustomStringConvertible, Sendable {
    case handleNotFound(String)
    case didNotFound(String)
    case noPDS(String)
    case unsupportedDID(String)

    public var description: String {
        switch self {
        case .handleNotFound(let handle): "Couldn't find @\(handle)."
        case .didNotFound(let did): "Couldn't find \(did)."
        case .noPDS(let did): "\(did) has no PDS."
        case .unsupportedDID(let did): "\(did) isn't a did:plc or did:web."
        }
    }
}

/// Handles → DIDs → documents → PDSes.
public struct IdentityResolver: Sendable {
    public var plc: URL
    /// XRPC services asked for handles DNS and HTTPS don't resolve (the dev network's PDSes).
    public var fallbackHandleResolvers: [URL]
    public var session: URLSession

    public init(plc: URL = URL(string: "https://plc.directory")!, fallbackHandleResolvers: [URL] = [], session: URLSession = .shared) {
        self.plc = plc
        self.fallbackHandleResolvers = fallbackHandleResolvers
        self.session = session
    }

    public static func isDID(_ text: String) -> Bool { text.hasPrefix("did:plc:") || text.hasPrefix("did:web:") }

    /// A handle (`alice.bsky.social`, with or without `@`) or a DID → a DID.
    public func resolveDID(_ identifier: String) async throws -> String {
        let text = identifier.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "@")).lowercased()
        if Self.isDID(text) { return text }
        return try await resolveHandle(text)
    }

    public func resolveHandle(_ handle: String) async throws -> String {
        // DNS first (`_atproto.<handle>` TXT "did=…"), then HTTPS.
        for record in await DNS.txt("_atproto." + handle) where record.hasPrefix("did=") {
            let did = String(record.dropFirst(4))
            if Self.isDID(did) { return did }
        }
        if let url = URL(string: "https://\(handle)/.well-known/atproto-did") {
            var request = URLRequest(url: url, timeoutInterval: 5)
            request.setValue("text/plain", forHTTPHeaderField: "Accept")
            if let (data, response) = try? await session.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200 {
                let did = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                if Self.isDID(did) { return did }
            }
        }
        for service in fallbackHandleResolvers {
            let request = XRPC.query("com.atproto.identity.resolveHandle", ["handle": handle], at: service)
            if let result = try? await XRPC.send(request, session: session), result.1.statusCode == 200,
               let did = (try? XRPC.object(result.0))?["did"] as? String {
                return did
            }
        }
        throw IdentityError.handleNotFound(handle)
    }

    public func document(_ did: String) async throws -> DIDDocument {
        let url: URL
        if did.hasPrefix("did:plc:") {
            url = plc.appendingPathComponent(did)
        } else if did.hasPrefix("did:web:") {
            let host = did.dropFirst("did:web:".count).replacingOccurrences(of: "%3A", with: ":")
            guard let web = URL(string: "https://\(host)/.well-known/did.json") else { throw IdentityError.unsupportedDID(did) }
            url = web
        } else {
            throw IdentityError.unsupportedDID(did)
        }
        let (data, response) = try await session.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw IdentityError.didNotFound(did) }
        let document = try JSONDecoder().decode(DIDDocument.self, from: data)
        guard document.id == did else { throw IdentityError.didNotFound(did) }
        return document
    }

    public func pds(_ did: String) async throws -> URL {
        guard let pds = try await document(did).pds else { throw IdentityError.noPDS(did) }
        return pds
    }

    /// The handle a DID claims, if the handle points back at the DID; otherwise nil.
    public func verifiedHandle(_ did: String) async -> String? {
        guard let document = try? await document(did), let handle = document.handle,
              (try? await resolveHandle(handle)) == did else { return nil }
        return handle
    }
}

/// TXT lookups through the system resolver (dnssd works on iOS and macOS).
enum DNS {
    static func txt(_ name: String, timeout: Duration = .seconds(3)) async -> [String] {
        await withCheckedContinuation { continuation in
            let query = TXTQuery(continuation: continuation)
            query.start(name: name, timeout: timeout)
        }
    }

    private final class TXTQuery: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<[String], Never>?
        private var records: [String] = []
        private var ref: DNSServiceRef?
        private let queue = DispatchQueue(label: "gadgat.dns")

        init(continuation: CheckedContinuation<[String], Never>) {
            self.continuation = continuation
        }

        func start(name: String, timeout: Duration) {
            let context = Unmanaged.passRetained(self).toOpaque()
            var ref: DNSServiceRef?
            // ReturnIntermediates: "no such record" comes back as an answer (most handles have no
            // _atproto TXT and resolve over HTTPS; without it each lookup waits out the timeout).
            let flags = DNSServiceFlags(kDNSServiceFlagsReturnIntermediates)
            let status = DNSServiceQueryRecord(&ref, flags, 0, name, UInt16(kDNSServiceType_TXT), UInt16(kDNSServiceClass_IN), { _, flags, _, error, _, type, _, length, data, _, context in
                guard let context else { return }
                let query = Unmanaged<TXTQuery>.fromOpaque(context).takeUnretainedValue()
                // Intermediates include CNAMEs on the way to the answer; keep going for those.
                if error == kDNSServiceErr_NoError, type != UInt16(kDNSServiceType_TXT) { return }
                if error == kDNSServiceErr_NoError, flags & UInt32(kDNSServiceFlagsAdd) != 0, let data {
                    query.add(TXTQuery.parse(Data(bytes: data, count: Int(length))))
                }
                if error != kDNSServiceErr_NoError || flags & UInt32(kDNSServiceFlagsMoreComing) == 0 {
                    query.finish()
                }
            }, context)
            guard status == kDNSServiceErr_NoError, let ref else {
                Unmanaged<TXTQuery>.fromOpaque(context).release()
                finish(release: false)
                return
            }
            lock.withLock { self.ref = ref }
            DNSServiceSetDispatchQueue(ref, queue)
            let seconds = Double(timeout.components.seconds) + Double(timeout.components.attoseconds) / 1e18
            queue.asyncAfter(deadline: .now() + seconds) { [self] in finish() }
        }

        private func add(_ strings: [String]) {
            lock.withLock { records += strings }
        }

        private func finish(release: Bool = true) {
            let (continuation, records, ref) = lock.withLock {
                defer { self.continuation = nil; self.ref = nil }
                return (self.continuation, self.records, self.ref)
            }
            guard let continuation else { return }
            if let ref { DNSServiceRefDeallocate(ref) }
            continuation.resume(returning: records)
            if release { Unmanaged.passUnretained(self).release() }
        }

        /// TXT rdata: length-prefixed strings.
        static func parse(_ data: Data) -> [String] {
            var strings: [String] = []
            var i = data.startIndex
            while i < data.endIndex {
                let length = Int(data[i])
                let start = data.index(after: i)
                let end = min(data.index(start, offsetBy: length), data.endIndex)
                strings.append(String(decoding: data[start..<end], as: UTF8.self))
                i = end
            }
            return strings
        }
    }
}
