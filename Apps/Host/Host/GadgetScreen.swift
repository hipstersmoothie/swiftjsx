import SwiftJSX
import SwiftJSXHost
import SwiftUI

/// An open gadget: its splash (its icon's glyph on its color) while it builds, then the
/// gadget itself under a slim bar with its name, Close, and what you can do with it.
struct GadgetScreen: View {
    @Bindable var library: Library
    let shown: Library.ShownGadget
    @Environment(\.scenePhase) private var scenePhase

    private var app: MiniApp { shown.app }
    private var running: RunningMiniApp? { library.running.flatMap { $0.app.id == app.id ? $0 : nil } }

    var body: some View {
        // The bar sits above the gadget, not over it: gadgets ignore the safe area to draw
        // edge to edge, so an inset would put their own bars and buttons under it.
        // The splash fills the whole sheet, bar included.
        ZStack {
            if running == nil {
                GadgetSplash(app: app, failure: library.launchFailure) {
                    Task { await library.open(app) }
                }
                .transition(.opacity)
            }
            VStack(spacing: 0) {
                GadgetBar(library: library, app: app, ready: running != nil)
                if let running {
                    ReactView(runtime: running.runtime)
                        .transition(.opacity)
                        .task(id: ObjectIdentifier(running)) { await recordScreens(running) }
                } else {
                    Spacer(minLength: 0)
                }
            }
        }
        .animation(.easeOut(duration: 0.22), value: running == nil)
        .onChange(of: scenePhase) { _, phase in
            // Leaving the app: what's on screen now is the last screen.
            if phase != .active, let running { record(running) }
        }
    }

    /// Pictures of the gadget's screen for "Jump back in": soon after it draws, then
    /// every few seconds while it's open (cheap: one draw of the window).
    private func recordScreens(_ running: RunningMiniApp) async {
        for _ in 0..<300 where running.runtime.lastCommit == nil {
            guard (try? await Task.sleep(for: .milliseconds(20))) != nil else { return }
        }
        guard (try? await Task.sleep(for: .seconds(1.5))) != nil else { return }
        while !Task.isCancelled {
            record(running)
            guard (try? await Task.sleep(for: .seconds(6))) != nil else { return }
        }
    }

    private func record(_ running: RunningMiniApp) {
        guard running.runtime.error == nil, let png = running.runtime.screenshot(scale: 1.25) else { return }
        library.recents.record(app.id, png: png)
    }
}

/// The bar over an open gadget: Close, its icon and name, and its menu.
private struct GadgetBar: View {
    @Bindable var library: Library
    let app: MiniApp
    let ready: Bool

    var body: some View {
        HStack(spacing: 10) {
            Button { library.closeRunning() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .bold))
                    .frame(width: 32, height: 32)
                    .background(.fill.tertiary, in: Circle())
            }
            .accessibilityLabel("Close")
            .accessibilityIdentifier("closeGadget")
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                AppIcon(icon: app.manifest.icon, flat: true).frame(width: 22, height: 22)
                Text(app.manifest.name)
                    .font(.system(.subheadline, design: .rounded, weight: .semibold))
                    .lineLimit(1)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            Menu {
                GadgetActions(library: library, app: app, inGadget: true)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 15, weight: .bold))
                    .frame(width: 32, height: 32)
                    .background(.fill.tertiary, in: Circle())
            }
            .accessibilityLabel("More")
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 14)
        .padding(.top, 14)
        .padding(.bottom, 8)
        // Over the splash, just the buttons: its color fills the screen.
        .background(.bar.opacity(ready ? 1 : 0))
        .overlay(alignment: .bottom) { Divider().opacity(ready ? 1 : 0) }
        .animation(.easeOut(duration: 0.22), value: ready)
    }
}

/// What a gadget shows while it builds: its glyph bouncing in on its color, then (when
/// it's the first open and it takes a moment) "Getting it ready…"; or why it didn't start.
struct GadgetSplash: View {
    let app: MiniApp
    var failure: String?
    var retry: () -> Void
    @State private var appeared = false
    @State private var slow = false

    var body: some View {
        let color = Color(manifest: app.manifest.icon.color ?? "blue")
        ZStack {
            Rectangle().fill(color.gradient).ignoresSafeArea()
            VStack(spacing: 18) {
                Image(systemName: app.manifest.icon.symbol ?? "app")
                    .font(.system(size: 76, weight: .semibold))
                    .symbolEffect(.bounce.up, options: .nonRepeating, value: appeared)
                    .symbolEffect(.breathe, isActive: slow && failure == nil)
                Text(app.manifest.name)
                    .font(.system(.title, design: .rounded, weight: .bold))
                if let failure {
                    VStack(spacing: 14) {
                        Text("\(app.manifest.name) didn't start.")
                            .font(.system(.headline, design: .rounded))
                        ScrollView {
                            Text(failure).font(.caption.monospaced()).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxHeight: 160)
                        .padding(12)
                        .background(.black.opacity(0.15), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        Button(action: retry) {
                            PillLabel(title: "Try Again", systemImage: "arrow.clockwise", color: Brand.card)
                                .foregroundStyle(Brand.ink)
                        }
                        .buttonStyle(.sticker)
                        .frame(maxWidth: 220)
                    }
                    .padding(.horizontal, 32)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
                } else {
                    Text("Getting it ready…")
                        .font(.system(.subheadline, design: .rounded, weight: .medium))
                        .opacity(slow ? 0.85 : 0)
                }
            }
            .foregroundStyle(color.glyph)
            .padding(.bottom, 40)
        }
        .animation(.easeOut(duration: 0.3), value: slow)
        .animation(.snappy, value: failure)
        .task {
            appeared = true
            // Cached builds open before this; a first open compiles for a moment.
            try? await Task.sleep(for: .seconds(0.9))
            slow = true
        }
    }
}

/// What you can do with a gadget, in its long-press menu and in its ⋯ menu when it's
/// open (where each one closes it first if it needs the library).
struct GadgetActions: View {
    @Bindable var library: Library
    let app: MiniApp
    var inGadget = false
    @Environment(\.openURL) private var openURL

    private var isMine: Bool { library.mine.contains { $0.id == app.id } }
    private var isInstalled: Bool { library.installed.contains { $0.id == app.id } }

    var body: some View {
        Button(isMine ? "Edit" : "Remix", systemImage: "wand.and.stars") { after { library.edit(app) } }
        if isMine {
            Button("Publish…", systemImage: "person.2") {
                after {
                    if library.account.isSignedIn { library.publishing = app } else { library.showAccount = true }
                }
            }
        }
        if isInstalled, let link = library.account.link(of: app) {
            ShareLink(item: link.url) { Label("Share Link", systemImage: "square.and.arrow.up") }
            let liked = library.account.isLiked(link)
            Button(liked ? "Unlike" : "Like", systemImage: liked ? "heart.slash" : "heart") {
                Task { await library.account.toggleLike(link) }
            }
            Button("Report…", systemImage: "exclamationmark.bubble") { openURL(Report.mail(name: app.manifest.name, url: link.url)) }
        }
        if isMine, case let count = library.account.likeCount(app), count > 0 {
            Label(count == 1 ? "1 person likes this" : "\(count) people like this", systemImage: "heart.fill")
        }
        if let update = library.account.updates[app.id] {
            Button("Update to v\(update.manifest.version)…", systemImage: "arrow.down.circle") { after { library.gadgetSheet = .gadget(update) } }
        }
        if !inGadget, isMine || isInstalled {
            Button("Delete", systemImage: "trash", role: .destructive) { library.delete(app) }
        }
    }

    private func after(_ action: @escaping () -> Void) {
        if inGadget { library.closeThen(action) } else { action() }
    }
}
