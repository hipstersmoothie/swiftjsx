import SwiftJSX
import SwiftJSXAtproto
import SwiftJSXHost
import SwiftUI

struct LibraryView: View {
    @Bindable var library: Library
    @Environment(\.openURL) private var openURL

    var body: some View {
        NavigationStack(path: $library.groupPath) {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if !library.account.shared.isEmpty {
                        sharedSection
                    }
                    if !library.account.groups.isEmpty || library.account.groupsNeedSignIn {
                        GroupsRow(library: library)
                    }
                    if !library.mine.isEmpty {
                        section("My Gadgets", library.mine)
                    }
                    if !library.installed.isEmpty {
                        section("From Friends", library.installed)
                    }
                    section("Examples", library.examples)
                }
                .padding()
            }
            .refreshable { await library.account.refresh() }
            .navigationTitle("Gadgets")
            .navigationDestination(for: AtmosphereGroup.self) { GroupView(group: $0, library: library) }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("New Gadget", systemImage: "plus") { library.create() }
                }
                ToolbarItemGroup(placement: .topBarLeading) {
                    Button("Settings", systemImage: "gearshape") { library.showSettings = true }
                    Button("Account", systemImage: library.account.isSignedIn ? "person.crop.circle.fill" : "person.crop.circle") {
                        library.showAccount = true
                    }
                    .overlay(alignment: .topTrailing) {
                        if !library.account.requests.isEmpty { Circle().fill(.red).frame(width: 8, height: 8) }
                    }
                }
            }
        }
        .sheet(isPresented: $library.showAccount) {
            AccountView(account: library.account)
        }
        .sheet(isPresented: $library.showWelcome, onDismiss: { UserDefaults.standard.set(true, forKey: "gadgat.welcomed") }) {
            AccountView(account: library.account, welcome: true)
        }
        .sheet(item: $library.publishing, onDismiss: { library.publishGroup = nil }) { app in
            PublishView(app: app, account: library.account, storage: library.storage, takePicture: library.publishTakesPicture,
                        group: library.publishGroup)
        }
        .sheet(item: $library.gadgetSheet) { subject in
            GadgetSheet(subject: subject, account: library.account) { library.installed($0) }
        }
        // Each app runs in its own runtime; dismissing the sheet ends it.
        .sheet(item: $library.running) { running in
            ReactView(runtime: running.runtime)
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $library.showSettings) {
            SettingsView(library: library)
        }
        .fullScreenCover(item: $library.editor) { editor in
            CreateView(editor: editor)
        }
        .alert("Something went wrong", isPresented: Binding { library.alert != nil } set: { if !$0 { library.alert = nil } }) {
            Button("OK") { library.alert = nil }
        } message: {
            Text(library.alert ?? "")
        }
    }

    private func section(_ title: String, _ apps: [MiniApp]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.title3.bold())
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 76, maximum: 96), spacing: 16, alignment: .top)], spacing: 20) {
                ForEach(apps) { app in
                    Button {
                        Task { await library.open(app) }
                    } label: {
                        AppTile(app: app, isLaunching: library.launching == app.id)
                    }
                    .buttonStyle(.plain)
                    .overlay(alignment: .topTrailing) {
                        if library.account.updates[app.id] != nil {
                            Image(systemName: "arrow.down.circle.fill").foregroundStyle(.white, .blue).font(.title3).offset(x: 4, y: -4)
                        }
                    }
                    .contextMenu {
                        let isMine = library.mine.contains { $0.id == app.id }
                        let isInstalled = library.installed.contains { $0.id == app.id }
                        Button(isMine ? "Edit" : "Remix", systemImage: "wand.and.stars") { library.edit(app) }
                        if isMine {
                            Button("Publish…", systemImage: "person.2") {
                                if library.account.isSignedIn { library.publishing = app } else { library.showAccount = true }
                            }
                        }
                        if isInstalled, let link = library.account.link(of: app) {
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
                            Button("Update to v\(update.manifest.version)…", systemImage: "arrow.down.circle") { library.gadgetSheet = .gadget(update) }
                        }
                        if isMine || isInstalled {
                            Button("Delete", systemImage: "trash", role: .destructive) { library.delete(app) }
                        }
                    } preview: {
                        AppPreview(app: app)
                    }
                }
            }
        }
    }
}

extension LibraryView {
    /// Gadgets people shared that aren't installed: tap for the permissions sheet.
    private var sharedSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Shared with You").font(.title3.bold())
                let new = library.account.shared.filter(library.account.isNew).count
                if new > 0 { Text("\(new) new").font(.subheadline.weight(.semibold)).foregroundStyle(.blue) }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 76, maximum: 96), spacing: 16, alignment: .top)], spacing: 20) {
                ForEach(library.account.shared, id: \.link) { gadget in
                    Button {
                        library.account.markSeen(gadget)
                        library.gadgetSheet = .gadget(gadget)
                    } label: {
                        VStack(spacing: 6) {
                            AppIcon(icon: gadget.manifest.icon).frame(width: 64, height: 64).opacity(0.85)
                                .overlay(alignment: .topTrailing) {
                                    if library.account.isNew(gadget) {
                                        Circle().fill(.blue).frame(width: 14, height: 14)
                                            .overlay(Circle().stroke(.background, lineWidth: 2)).offset(x: 4, y: -4)
                                    }
                                }
                            Text(gadget.manifest.name).font(.caption).lineLimit(1)
                            Text(library.account.name(gadget.link.repo)).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("shared-\(gadget.link.rkey)")
                    .contextMenu {
                        Button("Hide", systemImage: "eye.slash") { library.account.hide(gadget) }
                        Button("Report…", systemImage: "exclamationmark.bubble") { openURL(Report.mail(name: gadget.manifest.name, url: gadget.link.url)) }
                        Button("Block \(library.account.name(gadget.link.repo))", systemImage: "hand.raised", role: .destructive) {
                            Task { await library.account.block(gadget.link.repo) }
                        }
                    }
                }
            }
        }
    }
}

struct AppTile: View {
    let app: MiniApp
    var isLaunching = false

    var body: some View {
        VStack(spacing: 6) {
            AppIcon(icon: app.manifest.icon)
                .frame(width: 64, height: 64)
                .overlay {
                    if isLaunching {
                        RoundedRectangle(cornerRadius: 15, style: .continuous).fill(.black.opacity(0.35))
                        ProgressView().tint(.white)
                    }
                }
            Text(app.manifest.name)
                .font(.caption)
                .lineLimit(1)
                .foregroundStyle(.primary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(app.id)
    }
}

struct AppIcon: View {
    let icon: MiniAppManifest.Icon

    var body: some View {
        RoundedRectangle(cornerRadius: 15, style: .continuous)
            .fill(Color(manifest: icon.color ?? "blue").gradient)
            .overlay {
                Image(systemName: icon.symbol ?? "app")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(.white)
            }
    }
}

private struct AppPreview: View {
    let app: MiniApp

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                AppIcon(icon: app.manifest.icon).frame(width: 40, height: 40)
                VStack(alignment: .leading) {
                    Text(app.manifest.name).font(.headline)
                    Text("\(app.sources.count) files · v\(app.manifest.version)").font(.caption).foregroundStyle(.secondary)
                }
            }
            if let description = app.manifest.description { Text(description).font(.subheadline) }
            let access = app.manifest.permissions.map(\.rawValue) + app.manifest.network
            Text(access.isEmpty ? "No network or device access" : "Uses " + access.joined(separator: ", "))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding()
        .frame(width: 300, alignment: .leading)
    }
}

extension Color {
    /// A manifest color: a system color name or "#rrggbb".
    init(manifest name: String) {
        let named: [String: Color] = [
            "red": .red, "orange": .orange, "yellow": .yellow, "green": .green, "mint": .mint, "teal": .teal,
            "cyan": .cyan, "blue": .blue, "indigo": .indigo, "purple": .purple, "pink": .pink, "brown": .brown,
            "gray": .gray, "black": .black,
        ]
        if let color = named[name.lowercased()] {
            self = color
        } else if name.hasPrefix("#"), name.count == 7, let value = UInt32(name.dropFirst(), radix: 16) {
            self = Color(red: Double(value >> 16 & 0xff) / 255, green: Double(value >> 8 & 0xff) / 255, blue: Double(value & 0xff) / 255)
        } else {
            self = .blue
        }
    }
}

/// Reporting a shared gadget: an email to support@gadg.at with its link (gadg.at's
/// takedown list is how a report becomes a takedown, site/README.md).
enum Report {
    static let address = "support@gadg.at"

    static func mail(name: String, url: URL) -> URL {
        var parts = URLComponents()
        parts.scheme = "mailto"
        parts.path = address
        parts.queryItems = [
            URLQueryItem(name: "subject", value: "Report: \(name)"),
            URLQueryItem(name: "body", value: "Gadget: \(url.absoluteString)\n\nWhat's wrong with it:\n"),
        ]
        return parts.url ?? URL(string: "mailto:\(address)")!
    }
}
