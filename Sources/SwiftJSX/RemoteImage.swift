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
    private var loader: ImageLoader { runtime?.images ?? .shared }

    var body: some View {
        let url = node.string("src").flatMap(URL.init(string:))
        let refusal = url.flatMap { runtime?.loadRefusal($0) }
        // Cache hits render on the first frame, with no placeholder flash.
        let image = refusal != nil ? nil : url.flatMap { url in loaded?.url == url ? loaded?.image : loader.cached(url) }
        ZStack {
            if let image {
                if node.string("contentMode") == "fill" {
                    Color.clear
                        .overlay { platformImage(image).resizable().scaledToFill() }
                        .clipped()
                } else {
                    platformImage(image).resizable().scaledToFit()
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

    private let cache = NSCache<NSURL, PlatformImage>()
    private let session: URLSession
    private let lock = NSLock()
    private var inFlight: [URL: Task<PlatformImage, Error>] = [:]

    init(session: URLSession = .shared, costLimit: Int = 100 * 1024 * 1024) {
        self.session = session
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
            defer { inFlight = [:] }
            return Array(inFlight.values)
        }
        tasks.forEach { $0.cancel() }
        session.invalidateAndCancel()
    }

    func cached(_ url: URL) -> PlatformImage? {
        cache.object(forKey: url as NSURL)
    }

    func load(_ url: URL) async throws -> PlatformImage {
        if let image = cached(url) { return image }
        let task = lock.withLock {
            if let task = inFlight[url] { return task }
            let task = Task.detached(priority: .userInitiated) { [cache, session] in
                let (data, response) = try await session.data(from: url)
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
