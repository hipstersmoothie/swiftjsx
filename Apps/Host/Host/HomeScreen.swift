import SwiftJSXHost
import SwiftUI
import UIKit

/// A gadget on the Home Screen, with its own icon and name, opening like an app of its own.
///
/// iOS has no way for an app to put an icon on the Home Screen, but Safari does: Add to Home
/// Screen on gadg.at/homescreen makes a web app whose page hands straight over to
/// `at.gadg://open/<id>?from=home` (no prompt; the app opens the gadget full screen). The
/// page learns which gadget from the URL's fragment, which browsers never send, so gadg.at
/// doesn't. Its icon and name are in there too (`site/public/homescreen.html` reads them).
///
/// Not /home: in the Simulator, opening a URL whose path is /home stalls `openURL` for a
/// minute (iOS issues a sandbox extension for the path, and /home on a Mac is an automount).
enum HomeScreen {
    /// gadg.at's page, or (Debug, `--site <url>`) a local copy of the site's.
    static var page: URL {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "--site"), i + 1 < args.count, let url = URL(string: args[i + 1]) {
            return url
        }
        #endif
        return URL(string: "https://gadg.at/homescreen")!
    }

    /// The page for `app`: gadg.at/homescreen#id=…&name=…&color=…&icon=<base64 PNG>.
    @MainActor static func pageURL(for app: MiniApp) -> URL? {
        guard let png = iconPNG(app.manifest.icon) else { return nil }
        // Only unreserved characters stay as they are: base64's + / = are escaped (a + would
        // read as a space), and so is anything in the name.
        var unreserved = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        unreserved.insert(charactersIn: "-._~")
        let fields = [
            ("id", app.id),
            ("name", app.manifest.name),
            ("color", hex(Color(manifest: app.manifest.icon.color ?? "blue"))),
            ("icon", png.base64EncodedString()),
        ]
        let fragment = fields.map { "\($0)=\($1.addingPercentEncoding(withAllowedCharacters: unreserved) ?? "")" }.joined(separator: "&")
        return URL(string: page.absoluteString + "#" + fragment)
    }

    /// Opens the page in Safari (where these steps are), even when another browser is the
    /// default: `x-safari-https:` is Safari's own (iOS 17 and later). There's no
    /// `x-safari-http:`, so a local http page (Debug) opens in the default browser.
    @MainActor static func openInSafari(_ url: URL) {
        var target = url
        if url.scheme == "https", let safari = URL(string: "x-safari-" + url.absoluteString) { target = safari }
        UIApplication.shared.open(target) { opened in
            Automation.log("home screen: \(opened ? "opened" : "couldn't open") the \(url.scheme ?? "") page (\(url.absoluteString.count) characters)")
        }
    }

    /// The icon as iOS wants it: a square PNG with no corners of its own (it rounds them),
    /// 180 px (60 pt at 3x).
    @MainActor static func iconPNG(_ icon: MiniAppManifest.Icon) -> Data? {
        let renderer = ImageRenderer(content: HomeScreenIconArt(icon: icon).frame(width: 180, height: 180))
        renderer.scale = 1
        // The light look: a Home Screen icon doesn't change with dark mode.
        renderer.proposedSize = .init(width: 180, height: 180)
        return renderer.uiImage?.pngData()
    }

    /// `#rrggbb` for the page's background (its light look).
    static func hex(_ color: Color) -> String {
        let resolved = UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        resolved.getRed(&r, green: &g, blue: &b, alpha: &a)
        func byte(_ v: CGFloat) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(r), byte(g), byte(b))
    }
}

/// A gadget's icon edge to edge: `AppIcon`'s face (its color, the light from above, its glyph)
/// without the corners, for iOS to round.
struct HomeScreenIconArt: View {
    let icon: MiniAppManifest.Icon

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            let color = Color(manifest: icon.color ?? "blue")
            Rectangle().fill(color.gradient)
                .overlay {
                    LinearGradient(colors: [.white.opacity(0.3), .white.opacity(0)], startPoint: .top, endPoint: .center)
                }
                .overlay {
                    Image(systemName: icon.symbol ?? "app")
                        .font(.system(size: side * 0.44, weight: .semibold))
                        .foregroundStyle(color.glyph)
                        .shadow(color: .black.opacity(color.glyph == .white ? 0.15 : 0), radius: 1, y: 1)
                }
        }
        .environment(\.colorScheme, .light)
    }
}

/// What Add to Home Screen will do, before gadg.at hands over to Safari: what the icon will
/// look like, the taps in Safari, and Continue.
struct AddToHomeScreenSheet: View {
    let app: MiniApp
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 22) {
                    preview
                    VStack(spacing: 8) {
                        Text("\(app.manifest.name) on your Home Screen")
                            .font(.system(.title2, design: .rounded, weight: .bold))
                            .multilineTextAlignment(.center)
                        Text("It gets an icon of its own and opens straight into \(app.manifest.name), full screen, like an app.")
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        Step(number: 1, text: "Safari opens, with \(app.manifest.name).")
                        Step(number: 2, text: "Tap **⋯**, then **Share**, **View More** and **Add to Home Screen**.")
                        Step(number: 3, text: "Tap **Add**.")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Button {
                        guard let url = HomeScreen.pageURL(for: app) else {
                            Automation.log("home screen: no icon for \(app.id)")
                            return
                        }
                        dismiss()
                        HomeScreen.openInSafari(url)
                    } label: {
                        Label("Continue in Safari", systemImage: "safari")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 34)
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.roundedRectangle(radius: 16))
                    .tint(Brand.blue)
                    .accessibilityIdentifier("continueInSafari")
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 12)
            }
            .navigationTitle("Add to Home Screen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .presentationDetents([.large])
    }

    /// The icon as it'll be: on a bit of Home Screen, with its name under it.
    private var preview: some View {
        VStack(spacing: 7) {
            HomeScreenIconArt(icon: app.manifest.icon)
                .frame(width: 76, height: 76)
                .clipShape(RoundedRectangle(cornerRadius: 76 * 0.225, style: .continuous))
                .shadow(color: .black.opacity(0.18), radius: 8, y: 4)
            Text(app.manifest.name)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white)
                .lineLimit(1)
                .frame(maxWidth: 96)
        }
        .padding(.vertical, 26)
        .frame(maxWidth: .infinity)
        .background(
            LinearGradient(colors: [Color(hex: 0x3B2F6B), Color(hex: 0x1F6F8B)], startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 26, style: .continuous)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(app.manifest.name)'s icon")
    }

    private struct Step: View {
        let number: Int
        let text: LocalizedStringKey

        var body: some View {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("\(number)")
                    .font(.system(.subheadline, design: .rounded, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 26, height: 26)
                    .background(Brand.blue, in: Circle())
                    .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5 }
                Text(text)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// The app's root: the library, or (opened from a gadget's Home Screen icon) that gadget
/// alone, as if it were an app of its own. Closing it (once it has its bar back) goes down
/// to the library.
struct AppRoot: View {
    @Bindable var library: Library
    @Environment(\.scenePhase) private var scenePhase
    /// Launching, the library waits until the app's in front: a Home Screen icon's link comes
    /// in after the first frame, and the library shouldn't flash up before its gadget.
    @State private var settled = false

    var body: some View {
        ZStack {
            if !settled && !library.standalone {
                // As the launch screen is.
                Color(.systemBackground).ignoresSafeArea()
            } else if library.standalone, let shown = library.shown {
                GadgetScreen(library: library, shown: shown)
                    // Another gadget's icon: a new screen, not this one's state.
                    .id(shown.id)
                    .background(Color(.systemBackground))
                    .failureAlert(library)
                    .transition(.move(edge: .bottom))
                    .zIndex(1)
            } else {
                LibraryView(library: library)
            }
        }
        .task(id: scenePhase) {
            guard !settled, scenePhase == .active else { return }
            // The link, if there is one, is delivered by now; a beat more for its Task.
            try? await Task.sleep(for: .milliseconds(30))
            settled = true
        }
    }
}
