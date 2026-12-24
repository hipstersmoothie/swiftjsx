import SwiftJSX
import SwiftJSXHost
import SwiftUI

/// An open gadget: its splash (its icon's glyph on its color) while it builds, then the
/// gadget itself under a slim bar with its name, Close, and what you can do with it.
/// Full screen, the bar goes (and the status bar), leaving a small control in the corner:
/// in place when it's shown as a cover, or as a cover over the sheet.
struct GadgetScreen: View {
    @Bindable var library: Library
    let shown: Library.ShownGadget
    @Environment(\.scenePhase) private var scenePhase

    private var app: MiniApp { shown.app }
    private var running: RunningMiniApp? { library.running.flatMap { $0.app.id == app.id ? $0 : nil } }
    /// Full screen right here (a cover); from a sheet, full screen covers it instead.
    private var fullHere: Bool { shown.covers && library.fullScreen }
    /// The whole app, opened from its Home Screen icon: nothing of gadg.at's on it.
    private var bare: Bool { library.standalone && library.standaloneBare }
    private var coversSheet: Binding<Bool> {
        Binding { !shown.covers && library.fullScreen && running != nil } set: { on in
            if !on, library.fullScreen { library.setFullScreen(false) }
        }
    }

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
                // Full screen, in place or over the sheet (where VoiceOver could still find it).
                if !fullHere && !coversSheet.wrappedValue && !bare {
                    GadgetBar(library: library, app: app, ready: running != nil)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
                if let running, let stage = library.stage {
                    // While full screen covers the sheet, the gadget is over there.
                    GadgetStageView(stage: stage, active: !coversSheet.wrappedValue)
                        // A new build of it (an edit, an update) is a new stage.
                        .id(ObjectIdentifier(stage))
                        .ignoresSafeArea(.all, edges: fullHere || bare ? .all : [.bottom, .horizontal])
                        .transition(.opacity)
                        .task(id: ObjectIdentifier(running)) { await recordScreens(running) }
                } else {
                    Spacer(minLength: 0)
                }
            }
        }
        .overlay {
            if fullHere && !bare { FullScreenControl(library: library, app: app) }
        }
        .statusBarHidden(fullHere)
        .persistentSystemOverlays(fullHere ? .hidden : .automatic)
        .onChange(of: fullHere) { refreshSystemOverlays() }
        .animation(.easeOut(duration: 0.22), value: running == nil)
        // Not animated (Library.setFullScreen): the gadget moves into it as it appears,
        // so a cover sliding up would carry the gadget up from the bottom of the screen.
        .fullScreenCover(isPresented: coversSheet) {
            if let stage = library.stage {
                FullScreenGadget(library: library, app: app, stage: stage)
            }
        }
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
            if library.stage?.isMoving == true {
                guard (try? await Task.sleep(for: .milliseconds(300))) != nil else { return }
                continue
            }
            record(running)
            guard (try? await Task.sleep(for: .seconds(6))) != nil else { return }
        }
    }

    private func record(_ running: RunningMiniApp) {
        guard running.runtime.error == nil, library.stage?.isMoving != true, let png = running.runtime.screenshot(scale: 1.25) else { return }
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
                    // Room for a fingertip around it.
                    .padding(6).contentShape(Circle()).padding(-6)
            }
            .accessibilityLabel("Close")
            .accessibilityIdentifier("closeGadget")
            .hoverEffect(.highlight)
            // Escape closes it.
            .keyboardShortcut(.cancelAction)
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
                Button("Full Screen", systemImage: "arrow.up.left.and.arrow.down.right") { library.setFullScreen(true) }
                    .disabled(!ready)
                Section { GadgetActions(library: library, app: app, inGadget: true) }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 15, weight: .bold))
                    .frame(width: 32, height: 32)
                    .background(.fill.tertiary, in: Circle())
                    // Room for a fingertip around it.
                    .padding(6).contentShape(Circle()).padding(-6)
            }
            .accessibilityLabel("More")
            .hoverEffect(.highlight)
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 14)
        .padding(.top, 14)
        .padding(.bottom, 8)
        .clearOfWindowControls()
        // Over the splash, just the buttons: its color fills the screen.
        .background(.bar.opacity(ready ? 1 : 0))
        .overlay(alignment: .bottom) { Divider().opacity(ready ? 1 : 0) }
        .animation(.easeOut(duration: 0.22), value: ready)
    }
}

/// Full screen over the sheet: just the gadget, and the control to leave.
private struct FullScreenGadget: View {
    @Bindable var library: Library
    let app: MiniApp
    let stage: GadgetStage

    var body: some View {
        GadgetStageView(stage: stage)
            .id(ObjectIdentifier(stage))
            .ignoresSafeArea()
            .overlay { FullScreenControl(library: library, app: app) }
            .statusBarHidden()
            .persistentSystemOverlays(.hidden)
    }
}

/// The one thing of gadg.at's on a full-screen gadget: a small button in the corner. A tap
/// leaves full screen; holding it shows the rest (Close, Edit, Share…). It sits in the space
/// beside the Dynamic Island or notch where there is one, clear of the gadget's own bar,
/// and fades back after a moment so it doesn't sit over a game or a film.
struct FullScreenControl: View {
    @Bindable var library: Library
    let app: MiniApp
    /// Room around the 30-point button for a fingertip.
    private static let size: CGFloat = 46

    var body: some View {
        GeometryReader { proxy in
            let insets = proxy.safeAreaInsets
            // Portrait on a phone with a notch or the Island: the space beside it. Else just
            // inside the safe area's corner (landscape, iPad, a Home button).
            let beside = insets.top >= 44
            // Over the gadget's own UIKit view, so in a layer of its own: SwiftUI drawn over
            // a UIKit view doesn't get the touches (UIKit gives them to the view below).
            UIKitLayer(ExitFullScreenButton(library: library, app: app))
                .frame(width: Self.size, height: Self.size)
                .padding(.top, beside ? max(0, (insets.top - Self.size) / 2 - 4) : insets.top)
                .padding(.trailing, beside ? 18 : insets.trailing + 4)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .ignoresSafeArea()
        }
        .background {
            // Escape leaves full screen.
            Button("Exit Full Screen") { library.setFullScreen(false) }
                .keyboardShortcut(.cancelAction)
                .opacity(0).accessibilityHidden(true)
        }
    }
}

private struct ExitFullScreenButton: View {
    @Bindable var library: Library
    let app: MiniApp
    @State private var faded = false

    var body: some View {
        Menu {
            Button("Exit Full Screen", systemImage: "arrow.down.right.and.arrow.up.left") { library.setFullScreen(false) }
            Section { GadgetActions(library: library, app: app, inGadget: true) }
            Button("Close \(app.manifest.name)", systemImage: "xmark") { library.closeRunning() }
        } label: {
            Image(systemName: "arrow.down.right.and.arrow.up.left")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(.black.opacity(0.45), in: Circle())
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().strokeBorder(.white.opacity(0.25)))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
        } primaryAction: {
            library.setFullScreen(false)
        }
        .opacity(faded ? 0.5 : 1)
        .accessibilityLabel("Exit Full Screen")
        .accessibilityHint("Hold for more, like Close")
        .accessibilityIdentifier("exitFullScreen")
        .task {
            try? await Task.sleep(for: .seconds(2.5))
            withAnimation(.easeOut(duration: 0.6)) { faded = true }
        }
    }
}

/// SwiftUI in a UIKit view of its own, so it sits above (and takes touches over) a UIKit
/// view drawn before it, like the gadget's stage.
private struct UIKitLayer<Content: View>: UIViewControllerRepresentable {
    let content: Content
    init(_ content: Content) { self.content = content }

    func makeUIViewController(context: Context) -> UIHostingController<Content> {
        let host = UIHostingController(rootView: content)
        host.view.backgroundColor = .clear
        host.sizingOptions = []
        // Placed by the view around it: it may sit in the unsafe area on purpose (beside
        // the Island), and its own inset would push the content out of its frame.
        host.safeAreaRegions = []
        return host
    }

    func updateUIViewController(_ host: UIHostingController<Content>, context: Context) {
        host.rootView = content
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
            Rectangle().fill(color).ignoresSafeArea()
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
            Button("Share…", systemImage: "paperplane") {
                after {
                    if library.account.isSignedIn { library.publishing = app } else { library.showAccount = true }
                }
            }
        }
        // A Mac has no Home Screen, and Safari there can't make the icon.
        if !Device.isMac {
            Button("Add to Home Screen", systemImage: "plus.app") { after { library.addingToHomeScreen = app } }
        }
        Button("Add Widget", systemImage: "widget.small.badge.plus") { after { library.addingWidget = app } }
        // Yours, or a ready-made one (your data may be in it). Someone else's is theirs to
        // publish: Remix makes one that's yours.
        if isMine || !isInstalled {
            Button("Export as an App…", systemImage: "shippingbox") { after { library.exporting = app } }
        }
        if isInstalled, let link = library.account.link(of: app) {
            ShareLink(item: link.url) { Label("Share Link", systemImage: "square.and.arrow.up") }
            // A like is a notice in the author's inbox about a list's gadget; public ones have none.
            if !link.isPublic, library.account.isSignedIn {
                let liked = library.account.isLiked(link)
                Button(liked ? "Unlike" : "Like", systemImage: liked ? "heart.slash" : "heart") {
                    Task { await library.account.toggleLike(link) }
                }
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
            Button("Delete…", systemImage: "trash", role: .destructive) { library.deleting = app }
        }
    }

    private func after(_ action: @escaping () -> Void) {
        if inGadget { library.closeThen(action) } else { action() }
    }
}
