import SwiftJSXHost
import SwiftUI
import UIKit

/// The gadgets opened lately (the library's "Jump back in"), most recent first, and a
/// picture of each one's screen as it was last seen, kept in Caches.
@MainActor @Observable
final class Recents {
    private static let key = "gadgat.recents"
    private static let limit = 12

    private(set) var ids: [String]
    /// The last screen of each recent gadget that has one.
    private(set) var shots: [String: UIImage] = [:]
    @ObservationIgnored private let folder: URL

    init() {
        ids = UserDefaults.standard.stringArray(forKey: Self.key) ?? []
        folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("gadget-shots")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for id in ids {
            if let image = UIImage(contentsOfFile: file(id).path) { shots[id] = image }
        }
    }

    func opened(_ id: String) {
        ids.removeAll { $0 == id }
        ids.insert(id, at: 0)
        if ids.count > Self.limit {
            for gone in ids[Self.limit...] { forgetShot(gone) }
            ids = Array(ids.prefix(Self.limit))
        }
        UserDefaults.standard.set(ids, forKey: Self.key)
    }

    func forget(_ id: String) {
        ids.removeAll { $0 == id }
        UserDefaults.standard.set(ids, forKey: Self.key)
        forgetShot(id)
    }

    /// Keeps `png` (a gadget's screen) as its last screen.
    func record(_ id: String, png: Data) {
        let url = file(id)
        Task.detached(priority: .utility) {
            guard let image = UIImage(data: png), let jpeg = image.jpegData(compressionQuality: 0.72) else { return }
            try? jpeg.write(to: url, options: .atomic)
            let shown = UIImage(data: jpeg)
            await MainActor.run { [weak self] in
                guard let self, self.ids.contains(id) else { return }
                self.shots[id] = shown
            }
        }
    }

    private func forgetShot(_ id: String) {
        shots[id] = nil
        try? FileManager.default.removeItem(at: file(id))
    }

    private func file(_ id: String) -> URL {
        folder.appendingPathComponent(id.replacingOccurrences(of: "/", with: "_") + ".jpg")
    }
}

/// The pictures of the examples' first screens bundled in the app (Assets: `shot-<id>`, with
/// a dark one each), taken with `--example-shots`.
@MainActor enum ExampleShots {
    private static var known: [String: Bool] = [:]

    static func has(_ id: String) -> Bool {
        if let known = known[id] { return known }
        let found = UIImage(named: name(id)) != nil
        known[id] = found
        return found
    }

    static func name(_ id: String) -> String { "shot-\(id)" }

    /// Where an example goes in the gallery: a mix of useful and fun first, the ones that
    /// mostly show off a part of the kit last. One that isn't listed comes in between, by name.
    static func rank(_ id: String) -> Int {
        let name = String(id.split(separator: ".").last ?? "")
        if let first = first.firstIndex(of: name) { return first }
        return last.contains(name) ? 200 : 100
    }

    private static let first = ["habits", "duskroll", "weather", "beatpad", "recipes", "game2048", "sketchbook", "scribbleputt",
                                "water", "lens", "flashcards", "starfall", "fitness", "sproutling", "oddoneout", "bookclub"]
    private static let last: Set = ["settings", "social", "shop", "chat", "kanban", "calculator", "bluesky"]

    /// What an example is, for people (its manifest's description is for developers: the
    /// APIs it shows off). Nil for anything that isn't an example.
    static func blurb(_ app: MiniApp) -> String? {
        blurbs[app.id] ?? app.manifest.description
    }

    private static let blurbs: [String: String] = [
        "dev.swiftjsx.beatpad": "A drum machine with a keyboard and rainy nights.",
        "dev.swiftjsx.bluesky": "Bluesky's feeds, threads and profiles.",
        "dev.swiftjsx.bookclub": "Whose pick it is, what you're reading, and who's coming.",
        "dev.swiftjsx.calculator": "Exact decimals, and a scientific mode.",
        "dev.swiftjsx.chat": "Chat bubbles that queue up while you're offline.",
        "dev.swiftjsx.duskroll": "A 3D marble runner at sunset: switch lanes, hop hurdles, grab gems.",
        "dev.swiftjsx.embercrypt": "A pixel twin-stick shooter: survive the crypt's waves.",
        "dev.swiftjsx.fitness": "Activity rings and charts you can scrub through.",
        "dev.swiftjsx.flashcards": "Swipe through cards; the hard ones come back sooner.",
        "dev.swiftjsx.game2048": "Slide the tiles, merge the numbers, undo a move.",
        "dev.swiftjsx.habits": "Keep your streaks going, with calendars and heatmaps.",
        "dev.swiftjsx.hacker-news": "Top stories and their comments, scrolling forever.",
        "dev.swiftjsx.kanban": "Drag cards between columns.",
        "dev.swiftjsx.lens": "Point it at anything: it reads, describes and lifts out subjects.",
        "dev.swiftjsx.notes": "Markdown notes, side by side, with search.",
        "dev.swiftjsx.oddoneout": "A party game: one of you has a different secret word.",
        "dev.swiftjsx.pokedex": "Every creature in PokeAPI, in an endless grid.",
        "dev.swiftjsx.pulsar": "Neon vector arcade: guard the core from geometric swarms.",
        "dev.swiftjsx.recipes": "Find a recipe, then cook it step by step with timers.",
        "dev.swiftjsx.scribbleputt": "Mini-golf doodled in a notebook, 13 holes of ink and pencil.",
        "dev.swiftjsx.settings": "A settings screen: forms, pickers and appearance.",
        "dev.swiftjsx.shop": "A little store with a cart and a checkout.",
        "dev.swiftjsx.sketchbook": "A daily prompt, a shelf of drawings, and photo-filter looks.",
        "dev.swiftjsx.social": "A feed with stories, comments and hearts.",
        "dev.swiftjsx.sproutling": "An 8-bit platformer: hop a seedling through three stages.",
        "dev.swiftjsx.starfall": "Drop comets through the planets and catch the stars.",
        "dev.swiftjsx.todos": "A to-do list that syncs to your account, with a widget.",
        "dev.swiftjsx.water": "Eight glasses a day, in a screen that fills up. With widgets.",
        "dev.swiftjsx.weather": "The forecast, in colors that match the sky.",
    ]
}

/// A gadget's screen as a picture, top-aligned and cropped to whatever size it's given:
/// `image` if there is one, else the bundled picture of an example, else its icon's art.
struct GadgetShot: View {
    let app: MiniApp
    var image: UIImage?

    var body: some View {
        Color.clear
            // One wider than its card (a gadget open on an iPad) keeps its left side, where
            // titles and lists are.
            .overlay(alignment: .topLeading) {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else if ExampleShots.has(app.id) {
                    Image(ExampleShots.name(app.id)).resizable().scaledToFill()
                } else {
                    IconArt(icon: app.manifest.icon)
                }
            }
            .clipped()
            .accessibilityHidden(true)
    }
}

/// A gadget's icon as a big piece of art: its glyph large on its color.
struct IconArt: View {
    let icon: MiniAppManifest.Icon

    var body: some View {
        let color = Color(manifest: icon.color ?? "blue")
        GeometryReader { geo in
            Rectangle().fill(color)
                .overlay {
                    Image(systemName: icon.symbol ?? "app")
                        .font(.system(size: min(geo.size.width, geo.size.height) * 0.36, weight: .semibold))
                        .foregroundStyle(color.glyph.opacity(0.9))
                }
        }
    }
}
