import SwiftJSX
import SwiftJSXAtproto
import SwiftJSXHost
import SwiftUI

/// The home screen: gadg.at's mark on its dotted page, the gadgets you opened lately (as
/// they last looked), what's shared with you, your groups and your gadgets, and a gallery
/// of the examples. A gadget grows out of whatever you tapped.
struct LibraryView: View {
    @Bindable var library: Library
    @Namespace private var zoom
    @State private var pastTitle = false
    /// Room for bigger cards and wider margins (an iPad, a Mac; not a slim window).
    @Environment(\.horizontalSizeClass) private var sizeClass
    private var roomy: Bool { sizeClass == .regular }

    private var account: GadgatAccount { library.account }

    var body: some View {
        NavigationStack(path: $library.groupPath) {
            ScrollView {
                VStack(alignment: .leading, spacing: 32) {
                    header
                    if !recentApps.isEmpty { recentSection }
                    if !account.shared.isEmpty { sharedSection }
                    if !account.groups.isEmpty || account.groupsNeedSignIn {
                        GroupsRow(library: library)
                    }
                    mineSection
                    if !library.installed.isEmpty {
                        VStack(alignment: .leading, spacing: 14) {
                            SectionTitle("From Friends")
                            iconGrid(library.installed, section: "friends")
                        }
                    }
                    gallerySection
                }
                .padding(.horizontal, roomy ? 32 : 20)
                .padding(.bottom, 40)
                // A very wide window: the page keeps to the middle.
                .frame(maxWidth: 1240)
                .frame(maxWidth: .infinity)
            }
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 52 } action: { _, past in
                withAnimation(.easeOut(duration: 0.18)) { pastTitle = past }
            }
            .background { DotGrid() }
            .refreshable { await account.refresh() }
            .navigationTitle("Gadgets")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: AtmosphereGroup.self) { GroupView(group: $0, library: library) }
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Wordmark(size: 17).opacity(pastTitle ? 1 : 0)
                }
                ToolbarItem(placement: .topBarLeading) { accountButton }
                ToolbarItem(placement: .primaryAction) {
                    Button("New Gadget", systemImage: "plus") { library.create() }
                        .prominent(Brand.pink)
                }
            }
            .task(id: account.did) {
                if let did = account.did { await account.loadProfiles([did]) }
            }
        }
        .sheet(isPresented: $library.showAccount) {
            AccountSheet(library: library)
        }
        .fullScreenCover(isPresented: $library.showWelcome, onDismiss: { UserDefaults.standard.set(true, forKey: "gadgat.welcomed") }) {
            WelcomeView(account: library.account)
        }
        .sheet(item: $library.publishing, onDismiss: { library.publishGroup = nil }) { app in
            PublishView(app: app, account: library.account, storage: library.storage, takePicture: library.publishTakesPicture,
                        group: library.publishGroup)
        }
        .sheet(item: $library.addingToHomeScreen) { app in
            AddToHomeScreenSheet(app: app)
        }
        .sheet(item: $library.addingWidget) { app in
            AddWidgetSheet(library: library, app: app)
        }
        .sheet(item: $library.exporting) { app in
            ExportAppSheet(app: app, storage: library.storage)
        }
        .sheet(item: $library.gadgetSheet) { subject in
            GadgetSheet(subject: subject, account: library.account) { library.installed($0) }
        }
        // Each gadget runs in its own runtime; dismissing its sheet (or cover) ends it.
        .sheet(item: shownGadget(covers: false), onDismiss: { library.gadgetDismissed() }) { shown in
            GadgetScreen(library: library, shown: shown)
                .zoomed(from: shown.source, in: zoom)
                .presentationDragIndicator(.visible)
                // On an iPad or a Mac, a page: room for a gadget's columns, not a small form.
                .presentationSizing(.page)
        }
        // Full screen: the person's setting, or it's full screen from the start.
        .fullScreenCover(item: shownGadget(covers: true), onDismiss: { library.gadgetDismissed() }) { shown in
            GadgetScreen(library: library, shown: shown)
                .zoomed(from: shown.source, in: zoom)
        }
        // Automation (--example-shots): a fresh copy of an example, for the gallery.
        .sheet(item: $library.shooting) { shooting in
            PreviewShotView(shot: shooting.shot, app: shooting.app, storage: library.storage)
        }
        .sheet(isPresented: $library.showSettings) {
            SettingsView(library: library)
        }
        .fullScreenCover(item: $library.editor) { editor in
            CreateView(editor: editor)
        }
        .sheet(item: $library.settingUp, onDismiss: {
            let next = library.afterSetup
            library.afterSetup = nil
            next?()
        }) { reason in
            AgentSetupView(library: library, reason: reason)
        }
        .alert(library.deleting.map { "Delete “\($0.manifest.name)”?" } ?? "", isPresented: Binding { library.deleting != nil } set: { if !$0 { library.deleting = nil } },
               presenting: library.deleting) { app in
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) { withAnimation(.snappy) { library.delete(app) } }
        } message: { _ in
            Text(account.isSignedIn ? "The gadget and everything saved in it are deleted, here and in your account. This can't be undone."
                                    : "The gadget and everything saved in it are deleted. This can't be undone.")
        }
        .failureAlert(library)
    }

    // MARK: Top

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Wordmark(size: 34)
            Text("Little apps you make, use and share.")
                .font(.system(.subheadline, design: .rounded, weight: .medium))
                .foregroundStyle(Brand.muted)
        }
        .padding(.top, 4)
        .opacity(pastTitle ? 0 : 1)
    }

    /// The account: your picture once you're signed in (Settings are inside).
    private var accountButton: some View {
        Button { library.showAccount = true } label: {
            Group {
                if account.isSignedIn, let did = account.did {
                    PersonAvatar(did: did, account: account)
                } else {
                    Image(systemName: "person.crop.circle").font(.system(size: 22, weight: .medium))
                }
            }
            .frame(width: 30, height: 30)
            .overlay(alignment: .topTrailing) {
                if !account.requests.isEmpty {
                    Circle().fill(Brand.pink).frame(width: 10, height: 10)
                        .overlay(Circle().strokeBorder(Brand.background, lineWidth: 2))
                        .offset(x: 2, y: -2)
                }
            }
        }
        .tint(Brand.ink)
        .accessibilityLabel("Account")
    }

    // MARK: Jump back in

    private var recentApps: [MiniApp] {
        Array(library.recents.ids.compactMap { id in library.allApps.first { $0.id == id } }.prefix(8))
    }

    /// Wider where gadgets are: their pictures are the shape of the page they were in.
    private var recentWidth: CGFloat { roomy ? 160 : 124 }

    private var recentSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionTitle("Jump Back In")
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(recentApps) { app in
                        let source = "recent:\(app.id)"
                        Button { open(app, from: source) } label: {
                            VStack(alignment: .leading, spacing: 0) {
                                GadgetShot(app: app, image: library.recents.shots[app.id])
                                    .frame(width: recentWidth, height: roomy ? 206 : 188)
                                    .matchedTransitionSource(id: source, in: zoom)
                                Rectangle().fill(Brand.ink).frame(height: 2)
                                HStack(spacing: 6) {
                                    AppIcon(icon: app.manifest.icon, flat: true).frame(width: 20, height: 20)
                                    Text(app.manifest.name)
                                        .font(.system(.footnote, design: .rounded, weight: .semibold))
                                        .foregroundStyle(Brand.ink)
                                        .lineLimit(1)
                                }
                                .padding(.horizontal, 9).padding(.vertical, 8)
                            }
                            .frame(width: recentWidth)
                            .sticker(cornerRadius: 18)
                        }
                        .buttonStyle(.sticker)
                        .accessibilityLabel(app.manifest.name)
                        .accessibilityIdentifier("recent-\(app.id)")
                        .contextMenu { GadgetActions(library: library, app: app) }
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned)
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
        }
    }

    // MARK: Yours

    @ViewBuilder private var mineSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionTitle("My Gadgets")
            if library.mine.isEmpty {
                firstGadget
            } else {
                iconGrid(library.mine, section: "mine")
            }
        }
    }

    /// Before you've made one: what this is, and the way in.
    private var firstGadget: some View {
        Button { library.create() } label: {
            HStack(spacing: 16) {
                BrandMark().frame(width: 52, height: 52).rotationEffect(.degrees(-6))
                VStack(alignment: .leading, spacing: 4) {
                    Text("Make your first gadget")
                        .font(.system(.headline, design: .rounded, weight: .bold))
                    Text("Say what you want. It's built right here on your \(Device.noun).")
                        .font(.subheadline)
                        .foregroundStyle(Brand.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: "arrow.right").font(.headline)
            }
            .foregroundStyle(Brand.ink)
            .padding(16)
            .sticker(cornerRadius: 22, fill: Brand.butter)
        }
        .buttonStyle(.sticker)
        .accessibilityIdentifier("makeFirstGadget")
    }

    private func iconGrid(_ apps: [MiniApp], section: String) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 76, maximum: 96), spacing: 14, alignment: .top)], spacing: 20) {
            ForEach(apps) { app in
                let source = "\(section):\(app.id)"
                Button { open(app, from: source) } label: {
                    AppTile(app: app, zoom: zoom, source: source)
                }
                .buttonStyle(.sticker)
                .overlay(alignment: .topTrailing) {
                    if account.updates[app.id] != nil {
                        Image(systemName: "arrow.down.circle.fill").foregroundStyle(.white, Brand.blue).font(.title3).offset(x: 2, y: -6)
                    }
                }
                .accessibilityIdentifier(app.id)
                .contextMenu {
                    GadgetActions(library: library, app: app)
                } preview: {
                    GadgetPreview(app: app, image: library.recents.shots[app.id])
                }
            }
        }
    }

    // MARK: The gallery

    private var gallerySection: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionTitle("Made with gadg.at") {
                Text("Tap one to try it")
                    .font(.system(.footnote, design: .rounded, weight: .medium))
                    .foregroundStyle(Brand.muted)
            }
            // Two on a phone; as many as fit where there's room.
            LazyVGrid(columns: roomy ? [GridItem(.adaptive(minimum: 200, maximum: 300), spacing: 18, alignment: .top)]
                                     : [GridItem(.flexible(), spacing: 12, alignment: .top), GridItem(.flexible(), spacing: 12, alignment: .top)],
                      spacing: roomy ? 22 : 16) {
                ForEach(library.examples) { app in
                    let source = "example:\(app.id)"
                    Button { open(app, from: source) } label: {
                        GalleryCard(app: app, zoom: zoom, source: source, shotHeight: roomy ? 260 : 188)
                    }
                    .buttonStyle(.sticker)
                    .accessibilityLabel(app.manifest.name)
                    .accessibilityIdentifier(app.id)
                    .contextMenu {
                        GadgetActions(library: library, app: app)
                    } preview: {
                        GadgetPreview(app: app)
                    }
                }
            }
        }
    }

    private func open(_ app: MiniApp, from source: String) {
        Task { await library.open(app, from: source) }
    }
}

// MARK: Shared with you

extension LibraryView {
    /// Gadgets people shared that aren't installed: tap for the permissions sheet.
    private var sharedSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionTitle("Shared with You") {
                let new = account.shared.filter(account.isNew).count
                if new > 0 {
                    Text("\(new) new")
                        .font(.system(.footnote, design: .rounded, weight: .bold))
                        .foregroundStyle(Brand.onColor)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .sticker(cornerRadius: 999, fill: Brand.lime, lift: 2, line: 2)
                        .rotationEffect(.degrees(-3))
                }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 76, maximum: 96), spacing: 14, alignment: .top)], spacing: 20) {
                ForEach(account.shared, id: \.link) { gadget in
                    Button {
                        account.markSeen(gadget)
                        library.gadgetSheet = .gadget(gadget)
                    } label: {
                        VStack(spacing: 6) {
                            AppIcon(icon: gadget.manifest.icon).frame(width: 66, height: 66)
                                .overlay(alignment: .topTrailing) {
                                    if account.isNew(gadget) {
                                        Circle().fill(Brand.pink).frame(width: 16, height: 16)
                                            .overlay(Circle().strokeBorder(Brand.ink, lineWidth: 2)).offset(x: 4, y: -6)
                                    }
                                }
                            Text(gadget.manifest.name)
                                .font(.system(.caption, design: .rounded, weight: .semibold))
                                .foregroundStyle(Brand.ink)
                                .lineLimit(1)
                            Text(account.name(gadget.link.repo)).font(.caption2).foregroundStyle(Brand.muted).lineLimit(1)
                        }
                    }
                    .buttonStyle(.sticker)
                    .accessibilityIdentifier("shared-\(gadget.link.rkey)")
                    .contextMenu {
                        Button("Hide", systemImage: "eye.slash") { account.hide(gadget) }
                        Button("Report…", systemImage: "exclamationmark.bubble") {
                            UIApplication.shared.open(Report.mail(name: gadget.manifest.name, url: gadget.link.url))
                        }
                        Button("Block \(account.name(gadget.link.repo))", systemImage: "hand.raised", role: .destructive) {
                            Task { await account.block(gadget.link.repo) }
                        }
                    }
                }
            }
        }
    }
}

// MARK: Pieces

/// A gadget in a grid: its icon (where it grows from when it opens) and name.
struct AppTile: View {
    let app: MiniApp
    var zoom: Namespace.ID?
    var source: String?

    var body: some View {
        VStack(spacing: 7) {
            icon.frame(width: 66, height: 66)
            Text(app.manifest.name)
                .font(.system(.caption, design: .rounded, weight: .semibold))
                .lineLimit(1)
                .foregroundStyle(Brand.ink)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var icon: some View {
        if let zoom, let source {
            AppIcon(icon: app.manifest.icon).matchedTransitionSource(id: source, in: zoom)
        } else {
            AppIcon(icon: app.manifest.icon)
        }
    }
}

/// An example in the gallery: a picture of its first screen, its icon and name, and
/// what it is in a line or two.
private struct GalleryCard: View {
    let app: MiniApp
    let zoom: Namespace.ID
    let source: String
    let shotHeight: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            GadgetShot(app: app)
                .frame(height: shotHeight)
                .frame(maxWidth: .infinity)
                .matchedTransitionSource(id: source, in: zoom)
            Rectangle().fill(Brand.ink).frame(height: 2)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 7) {
                    AppIcon(icon: app.manifest.icon, flat: true).frame(width: 22, height: 22)
                    Text(app.manifest.name)
                        .font(.system(.subheadline, design: .rounded, weight: .bold))
                        .lineLimit(1)
                }
                Text(ExampleShots.blurb(app) ?? " ")
                    .font(.caption)
                    .foregroundStyle(Brand.muted)
                    .lineLimit(2, reservesSpace: true)
                    .multilineTextAlignment(.leading)
            }
            .foregroundStyle(Brand.ink)
            .padding(10)
        }
        .sticker(cornerRadius: 20)
    }
}

/// A long-pressed gadget: its screen (as you left it, or the example's), name and what it is.
private struct GadgetPreview: View {
    let app: MiniApp
    var image: UIImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            GadgetShot(app: app, image: image).frame(width: 280, height: 360)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    AppIcon(icon: app.manifest.icon, flat: true).frame(width: 26, height: 26)
                    Text(app.manifest.name).font(.system(.headline, design: .rounded, weight: .bold))
                }
                if let description = app.manifest.description {
                    Text(description).font(.footnote).foregroundStyle(.secondary).lineLimit(3)
                }
                let access = app.manifest.permissions.map(\.rawValue) + app.manifest.network
                Text(access.isEmpty ? "No network or device access" : "Uses " + access.joined(separator: ", "))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .padding(14)
            .frame(width: 280, alignment: .leading)
        }
    }
}

/// A gadget's icon: its glyph on its color, outlined in ink on a hard
/// shadow like the site's tiles (`flat`: just the face, for small icons in rows and bars).
struct AppIcon: View {
    let icon: MiniAppManifest.Icon
    var flat = false

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            let lift = flat ? 0 : (side * 0.06).rounded()
            let face = side - lift
            let color = Color(manifest: icon.color ?? "blue")
            let shape = RoundedRectangle(cornerRadius: face * 0.26, style: .continuous)
            let art = shape.fill(color)
                .overlay {
                    Image(systemName: icon.symbol ?? "app")
                        .font(.system(size: face * 0.44, weight: .semibold))
                        .foregroundStyle(color.glyph)
                }
                .frame(width: face, height: face)
            if flat {
                art
            } else {
                art.modifier(Sticker(shape: shape, fill: .clear, lift: lift, line: max(1.5, (face * 0.036 * 2).rounded() / 2)))
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

extension LibraryView {
    /// The shown gadget, if it's shown that way (in a sheet, or covering the screen).
    func shownGadget(covers: Bool) -> Binding<Library.ShownGadget?> {
        Binding { library.shown?.covers == covers ? library.shown : nil } set: { library.shown = $0 }
    }
}

extension View {
    /// What went wrong (`Library.alert`), wherever the app's root is.
    func failureAlert(_ library: Library) -> some View {
        alert("Something went wrong", isPresented: Binding { library.alert != nil } set: { if !$0 { library.alert = nil } }) {
            Button("OK") { library.alert = nil }
        } message: {
            Text(library.alert ?? "")
        }
    }

    /// Grows out of `source` when there is one (the zoom transition), else the usual sheet.
    @ViewBuilder func zoomed(from source: String?, in namespace: Namespace.ID) -> some View {
        if let source {
            navigationTransition(.zoom(sourceID: source, in: namespace))
        } else {
            self
        }
    }

    /// A prominent toolbar button in `color` (Liquid Glass's tinted button on iOS 26).
    @ViewBuilder func prominent(_ color: Color) -> some View {
        if #available(iOS 26, *) {
            foregroundStyle(color.luminance > 0.25 ? Brand.onColor : .white).buttonStyle(.glassProminent).tint(color)
        } else {
            tint(color)
        }
    }
}

/// The account sheet, with the agent's settings inside it.
private struct AccountSheet: View {
    @Bindable var library: Library
    @State private var showSettings = false

    var body: some View {
        AccountView(account: library.account,
                    agent: .init(detail: library.agentSettings.model?.name ?? "Not set up") { showSettings = true },
                    opensGadgetsFullScreen: $library.opensGadgetsFullScreen)
            .sheet(isPresented: $showSettings) { SettingsView(library: library) }
    }
}
