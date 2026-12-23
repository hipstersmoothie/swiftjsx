import SwiftUI
#if canImport(UIKit)
import UIKit
typealias PlatformImage = UIImage
#else
import AppKit
typealias PlatformImage = NSImage
#endif

/// `<Image src="https://…">`: loads through `ImageLoader` (memory cache,
/// de-duplicated requests, decoded off the main thread), shows a placeholder
/// meanwhile, and fades the image in. `onLoad` / `onError` fire once per
/// `src`, like on the web, even when a lazy container re-creates the view.
///
/// `contentMode="fill"` covers whatever size the view is given and clips
/// (CSS `object-fit: cover`); "fit" (default) letterboxes.
struct RemoteImage: View {
    let node: Node
    @Environment(\.jsxRuntime) private var runtime
    @State private var loaded: (url: URL, image: PlatformImage)?
    @State private var failed: URL?
    private var loader: ImageLoader { runtime?.images ?? .still }

    var body: some View {
        let url = node.string("src").flatMap(URL.init(string:))
        let refusal = url.flatMap { runtime?.loadRefusal($0) }
        // Cache hits render on the first frame, with no placeholder flash.
        let image = refusal != nil ? nil : url.flatMap { url in loaded?.url == url ? loaded?.image : loader.cached(url) }
        ZStack {
            if let image {
                if node.string("contentMode") == "fill" {
                    Color.clear
                        .overlay { picture(image).scaledToFill() }
                        .clipped()
                } else {
                    picture(image).scaledToFit()
                }
            } else if node.children.contains(where: { !$0.isAttachment }) {
                // Your own placeholder / error content: the Image's children.
                ZStack { Children(node: node) }
            } else if url != nil, failed == url {
                Image(systemName: "photo")
                    .foregroundStyle(.secondary)
            } else if node.string("placeholder") == "none" {
                Color.clear
            } else {
                Color.secondary.opacity(0.12)
            }
        }
        .animation(.easeOut(duration: 0.2), value: loaded?.url)
        .task(id: url) {
            guard let url else { return }
            if let refusal {
                // A guest's image from a host its manifest doesn't list.
                failed = url
                report(url, "onError", ["message": refusal])
                return
            }
            do {
                let image = try await loader.load(url)
                if loaded?.url != url { loaded = (url, image) }
                failed = nil
                report(url, "onLoad", ["width": image.size.width, "height": image.size.height])
            } catch is CancellationError {
            } catch {
                failed = url
                report(url, "onError", ["message": error.localizedDescription])
            }
        }
    }

    @ViewBuilder
    private func picture(_ image: PlatformImage) -> some View {
        if runtime == nil { fullColor(platformImage(image).resizable()) } else { platformImage(image).resizable() }
    }

    private func report(_ url: URL, _ event: String, _ payload: [String: Any]) {
        guard node.reportedImageURL != url else { return }
        node.reportedImageURL = url
        runtime?.dispatch(node.id, event, payload)
    }
}

func platformImage(_ image: PlatformImage) -> Image {
    #if canImport(UIKit)
    Image(uiImage: image)
    #else
    Image(nsImage: image)
    #endif
}

/// Image cache for `<Image src>`, video posters and canvas images. The
/// host's app uses `shared`; each guest has its own (its own session and
/// cookies, nothing seen by other guests), emptied when it closes.
final class ImageLoader: @unchecked Sendable {
    static let shared = ImageLoader()
    /// For trees drawn with no runtime (widgets): every `data:` URL is decoded on the spot,
    /// since nothing loads later.
    static let still = ImageLoader(costLimit: 8 * 1024 * 1024, inlineLimit: .max)

    private let cache = NSCache<NSURL, PlatformImage>()
    private let session: URLSession
    private let lock = NSLock()
    /// After `close()` (under `lock`): nothing more loads.
    private var closed = false
    private var inFlight: [URL: Task<PlatformImage, Error>] = [:]

    private let inlineLimit: Int

    init(session: URLSession = .shared, costLimit: Int = 100 * 1024 * 1024, inlineLimit: Int = ImageLoader.inlineDataLimit) {
        self.session = session
        self.inlineLimit = inlineLimit
        cache.totalCostLimit = costLimit
    }

    /// A guest's: its own ephemeral session, and a smaller cache.
    static func guest() -> ImageLoader {
        ImageLoader(session: URLSession(configuration: WebHost.guestConfiguration()), costLimit: 50 * 1024 * 1024)
    }

    /// Drops the cache and cancels loads (a guest closing).
    func close() {
        cache.removeAllObjects()
        let tasks = lock.withLock { () -> [Task<PlatformImage, Error>] in
            defer { inFlight = [:]; closed = true }
            return Array(inFlight.values)
        }
        tasks.forEach { $0.cancel() }
        session.invalidateAndCancel()
    }

    /// The image if it's ready now. A small `data:` URL (a profile picture) is decoded
    /// here, so it draws on the first frame, and in widgets, which never run the load.
    func cached(_ url: URL) -> PlatformImage? {
        if let image = cache.object(forKey: url as NSURL) { return image }
        guard url.scheme?.lowercased() == "data", url.absoluteString.utf8.count <= inlineLimit,
              let data = Self.decodeDataURL(url.absoluteString), let image = PlatformImage(data: data) else { return nil }
        #if canImport(UIKit)
        let pixels = image.size.width * image.size.height * image.scale * image.scale
        #else
        let pixels = image.size.width * image.size.height
        #endif
        cache.setObject(image, forKey: url as NSURL, cost: Int(pixels) * 4)
        return image
    }

    /// `data:` URLs up to this long are decoded on the spot (about 190 KB of image).
    static let inlineDataLimit = 256 * 1024

    /// A base64 `data:` URL's bytes (`data:image/jpeg;base64,…`); nil for others.
    static func decodeDataURL(_ text: String) -> Data? {
        guard let comma = text.firstIndex(of: ","), text[..<comma].lowercased().hasSuffix(";base64") else { return nil }
        return Data(base64Encoded: String(text[text.index(after: comma)...]), options: .ignoreUnknownCharacters)
    }

    /// The URL's bytes. The task is made under the lock `close()` takes first: a session that's
    /// been invalidated throws an Objective-C exception when asked for one, ending the app.
    private func download(_ url: URL) async throws -> (Data, URLResponse) {
        try await withCheckedThrowingContinuation { continuation in
            let task = lock.withLock {
                closed ? nil : session.dataTask(with: url) { data, response, error in
                    if let data, let response {
                        continuation.resume(returning: (data, response))
                    } else {
                        continuation.resume(throwing: error ?? URLError(.unknown))
                    }
                }
            }
            if let task { task.resume() } else { continuation.resume(throwing: CancellationError()) }
        }
    }

    func load(_ url: URL) async throws -> PlatformImage {
        if let image = cached(url) { return image }
        let task = lock.withLock {
            if let task = inFlight[url] { return task }
            let task = Task.detached(priority: .userInitiated) { [self, cache] in
                let (data, response) = try await download(url)
                if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                    throw URLError(.badServerResponse)
                }
                guard let image = PlatformImage(data: data) else { throw URLError(.cannotDecodeContentData) }
                #if canImport(UIKit)
                // Decode now, off the main thread, instead of on first draw.
                let ready = await image.byPreparingForDisplay() ?? image
                let pixels = ready.size.width * ready.size.height * ready.scale * ready.scale
                #else
                let ready = image
                let pixels = ready.size.width * ready.size.height
                #endif
                cache.setObject(ready, forKey: url as NSURL, cost: Int(pixels) * 4)
                return ready
            }
            inFlight[url] = task
            return task
        }
        defer { lock.withLock { inFlight[url] = nil } }
        return try await task.value
    }
}
