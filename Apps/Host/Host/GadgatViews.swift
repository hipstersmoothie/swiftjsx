import AuthenticationServices
import SwiftJSX
import SwiftJSXAtproto
import SwiftJSXCompiler
import SwiftJSXHost
import SwiftUI

// MARK: Account

struct AccountView: View {
    @Bindable var account: GadgatAccount
    /// The first-launch sheet: what an account is for, and "Not Now".
    var welcome = false
    /// The agent's settings (the library's account sheet has them inside).
    var agent: AgentRow?
    struct AgentRow {
        /// The model, or "Not set up".
        let detail: String
        let open: () -> Void
    }
    /// The library's setting: gadgets open full screen rather than in a sheet.
    var opensGadgetsFullScreen: Binding<Bool>?
    @Environment(\.webAuthenticationSession) private var webAuth
    @Environment(\.dismiss) private var dismiss
    @State private var handle = ""
    @State private var signingIn = false

    var body: some View {
        NavigationStack {
            Form { Group {
                if account.isSignedIn { signedIn } else { signedOut }
                if let agent {
                    Section {
                        Button(action: agent.open) {
                            HStack {
                                Label("AI Model", systemImage: "sparkles")
                                Spacer()
                                Text(agent.detail).foregroundStyle(.secondary).lineLimit(1)
                                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                            }
                        }
                        .foregroundStyle(.primary)
                        .accessibilityIdentifier("agentSettings")
                    } footer: {
                        Text("What builds your gadgets, what it costs, and your key.")
                    }
                }
                if let opensGadgetsFullScreen {
                    Section {
                        Toggle(isOn: opensGadgetsFullScreen) {
                            Label("Open Gadgets Full Screen", systemImage: "arrow.up.left.and.arrow.down.right")
                        }
                        .accessibilityIdentifier("opensGadgetsFullScreen")
                    } footer: {
                        Text("Gadgets fill the screen instead of opening in a card you swipe down. Any gadget can also go all the way full screen, with no bar, from its ⋯ menu.")
                    }
                }
                AboutSection()
            }.listRowBackground(Brand.card) }
            .brandForm()
            .navigationTitle("Account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: welcome ? .cancellationAction : .confirmationAction) {
                    Button(welcome && !account.isSignedIn ? "Not Now" : "Done") { dismiss() }
                }
            }
            .refreshable { await account.refresh() }
            .onChange(of: account.isSignedIn) { if welcome && account.isSignedIn { dismiss() } }
        }
    }

    @ViewBuilder private var signedOut: some View {
        if welcome {
            Section {
                Text("Sign in with your Bluesky account to keep your gadgets' data in your own account, use it on all your devices, and share gadgets with friends.")
                Text("You can do this later: until then, everything stays on this \(Device.noun).").foregroundStyle(.secondary)
            }
        }
        Section {
            TextField("you.bsky.social", text: $handle)
                .textContentType(.username)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .onSubmit(signIn)
                .accessibilityIdentifier("handle")
            Button(action: signIn) {
                HStack {
                    Text("Sign In")
                    if signingIn { Spacer(); ProgressView() }
                }
            }
            .disabled(handle.isEmpty || signingIn)
            .accessibilityIdentifier("signIn")
        } header: {
            Text("Your Bluesky handle")
        } footer: {
            Text("Your gadgets and their data are kept in your own account's private storage, shared only with the people you pick. Any atproto account works.")
        }
        Section {
            Link("Create a Bluesky Account", destination: URL(string: "https://bsky.app")!)
        } header: {
            Text("No account yet?")
        } footer: {
            Text("It's free. Come back and sign in with its handle.")
        }
        if let error = account.error {
            Section { Text(error).foregroundStyle(.red).font(.footnote) }
        }
    }

    private func signIn() {
        guard !handle.isEmpty, !signingIn else { return }
        signingIn = true
        account.error = nil
        Task {
            defer { signingIn = false }
            do {
                try await account.signIn(handle, webAuth: webAuth)
            } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
                return
            } catch {
                account.error = readable(error)
            }
        }
    }

    @ViewBuilder private var signedIn: some View {
        Section {
            LabeledContent("Signed in as", value: account.handle.map { "@\($0)" } ?? account.did ?? "")
                .accessibilityIdentifier("signedInAs")
        }
        Section("Asking for access") {
            if account.requests.isEmpty {
                Text("No requests").foregroundStyle(.secondary)
            }
            ForEach(account.requests) { request in
                VStack(alignment: .leading, spacing: 6) {
                    Text("\(account.name(request.author)) wants to be on “\(request.space.skey.capitalized)”").font(.subheadline)
                    if let message = request.message { Text(message).font(.footnote).foregroundStyle(.secondary) }
                    HStack {
                        Button("Let In") { Task { await account.approve(request) } }.buttonStyle(.borderedProminent).foregroundStyle(Brand.onColor).tint(Brand.teal)
                        Button("Ignore") { account.dismiss(request) }.buttonStyle(.bordered)
                        Spacer()
                        Menu {
                            Button("Block \(account.name(request.author))", role: .destructive) { Task { await account.block(request.author) } }
                        } label: { Image(systemName: "ellipsis.circle") }
                    }
                }
                .padding(.vertical, 4)
            }
        }
        Section {
            if account.audiences.isEmpty {
                Text("Share a gadget with people to start a list.").foregroundStyle(.secondary)
            }
            ForEach(account.audiences, id: \.self) { audience in
                VStack(alignment: .leading, spacing: 2) {
                    Text(audience.skey.capitalized).font(.subheadline.bold())
                    let people = account.members[audience] ?? []
                    Text(people.isEmpty ? "Only you" : people.map(account.name).joined(separator: ", "))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("Your lists")
        } footer: {
            Text("Everyone on a list gets every gadget you share with it. Gadgets and their data are stored in your account, not encrypted: whoever runs your account's server could read them. Gadgets you share with everyone are public.")
        }
        if let error = account.error {
            Section { Text(error).foregroundStyle(.red).font(.footnote) }
        }
        Section {
            Button("Sign Out", role: .destructive) { Task { await account.logout() } }
        }
    }
}

/// The fresh copy, running in its own sheet until its picture is taken.
struct PreviewShotView: View {
    let shot: PreviewShot
    let app: MiniApp
    let storage: HostStorage
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            if let running = shot.running {
                ReactView(runtime: running.runtime).allowsHitTesting(false)
            } else {
                ProgressView()
            }
        }
        .safeAreaInset(edge: .bottom) {
            // Hidden while the picture is taken (it would be in it).
            Label("Taking a picture of a fresh copy…", systemImage: "camera").font(.footnote)
                .padding(10).background(.thinMaterial, in: Capsule()).padding(.bottom, 8)
                .opacity(shot.capturing ? 0 : 1)
        }
        .interactiveDismissDisabled()
        .task {
            await shot.take(app, storage: storage)
            dismiss()
        }
    }
}

/// Runs a gadget with empty storage, in view, and takes its picture: a preview with none
/// of the author's data. Also saved next to the package (for automation).
@MainActor @Observable
final class PreviewShot {
    static let size = CGSize(width: 240, height: 440)
    private(set) var running: RunningMiniApp?
    /// The picture (the user can drop it, or reuse the last one saved next to the package).
    var picture: Data?
    private(set) var failed: String?
    private(set) var capturing = false
    private var folder: URL?

    func take(_ app: MiniApp, storage: HostStorage) async {
        guard running == nil else { return }
        failed = nil
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("preview-\(UUID().uuidString)")
        self.folder = folder
        let compiler = GuestCompiler(mode: .production, cacheDirectory: storage.buildCache)
        defer { compiler.close() }
        do {
            let running = try await RunningMiniApp.launch(app, compiler: compiler, storage: HostStorage(root: folder))
            self.running = running
            for _ in 0..<300 where running.runtime.lastCommit == nil && running.runtime.error == nil { try? await Task.sleep(for: .milliseconds(10)) }
            try? await Task.sleep(for: .seconds(2.5))  // images and first fetches
            capturing = true
            defer { capturing = false }
            try? await Task.sleep(for: .milliseconds(150))
            guard self.running === running, running.runtime.error == nil, let png = running.runtime.screenshot(scale: 2),
                  let image = UIImage(data: png), let jpeg = image.jpegData(compressionQuality: 0.75) else {
                failed = "No picture: \(app.manifest.name) didn't draw."
                return
            }
            picture = jpeg
            try? jpeg.write(to: GadgetMeta.previewURL(storage, app.id), options: .atomic)
        } catch {
            failed = "No picture: \(error)"
        }
    }

    func stop() {
        running?.close()
        running = nil
        if let folder { try? FileManager.default.removeItem(at: folder) }
    }
}

// MARK: Install

/// What opening a link or a shared gadget shows: who made it and what it may do, then
/// Install (or Update), or "Ask for Access" when the user isn't in.
struct GadgetSheet: View {
    enum Subject: Identifiable {
        case link(GadgetLink)
        case gadget(RemoteGadget)
        var id: String {
            switch self {
            case .link(let link): link.description
            case .gadget(let gadget): gadget.link.description + gadget.cid
            }
        }
    }

    let subject: Subject
    @Bindable var account: GadgatAccount
    var onInstalled: (MiniApp) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.webAuthenticationSession) private var webAuth
    /// Collections the user lets it publish publicly (off until they turn one on).
    @State private var allowPublishing: Set<String> = []
    @State private var state: GadgatAccount.LinkState?
    @State private var preview: UIImage?
    @State private var working = false
    @State private var asked = false
    @State private var message = ""
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form { Group {
                if !account.isSignedIn && !isPublic {
                    Section { Text("Sign in to open gadgets shared with you.") }
                } else if let state {
                    switch state {
                    case .gadget(let gadget): details(gadget)
                    case .needsAccess(let link): access(link)
                    }
                } else if error == nil {
                    ProgressView()
                }
                if let error { Section { Text(error).foregroundStyle(.red).font(.footnote) } }
            }.listRowBackground(Brand.card) }
            .brandForm()
            .navigationTitle("Gadget")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .task { await load() }
        }
    }

    private var isPublic: Bool {
        switch subject {
        case .link(let link): link.isPublic
        case .gadget(let gadget): gadget.link.isPublic
        }
    }

    private func load() async {
        switch subject {
        case .gadget(let gadget): state = .gadget(gadget)
        case .link(let link):
            do { state = try await account.lookup(link) } catch { self.error = "\(error)" }
        }
        if case .gadget(let gadget)? = state, let data = await account.preview(gadget) { preview = UIImage(data: data) }
    }

    @ViewBuilder private func details(_ gadget: RemoteGadget) -> some View {
        let manifest = gadget.manifest
        let installed = GadgetMeta.load(account.storage, gadget.installID).installedFrom
        Section {
            HStack(spacing: 12) {
                AppIcon(icon: manifest.icon).frame(width: 56, height: 56)
                VStack(alignment: .leading) {
                    Text(manifest.name).font(.headline)
                    Text("by \(account.name(gadget.link.repo)) · v\(manifest.version)").font(.footnote).foregroundStyle(.secondary)
                    if gadget.link.isPublic {
                        Label("Public on gadg.at", systemImage: "globe").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if let description = manifest.description { Text(description) }
            if let preview {
                Image(uiImage: preview).resizable().scaledToFit().frame(maxHeight: 320).frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            if gadget.forkedFrom != nil { Label("A remix", systemImage: "wand.and.stars").font(.footnote) }
        }
        Section {
            if manifest.permissions.isEmpty && manifest.network.isEmpty {
                Label("Nothing: it stays on this \(Device.noun) and can't go online", systemImage: "lock")
            }
            ForEach(manifest.permissions, id: \.self) { permission in
                Label(Self.describe(permission), systemImage: "hand.raised")
            }
            ForEach(manifest.network, id: \.self) { host in
                Label("Go online to \(host)", systemImage: "network")
            }
            ForEach(manifest.toggles, id: \.id) { toggle in
                Label("Offer “\(toggle.title)” as a Control Center toggle", systemImage: "switch.2")
            }
            if let share = manifest.shareTarget {
                Label("Take \(share.accepts.joined(separator: " and ")) you share to it (“\(share.title)”)", systemImage: "square.and.arrow.down")
            }
            if let background = manifest.background {
                Label("Run in the background, at most every \(background.minutes < 60 ? "\(background.minutes) minutes" : background.minutes == 60 ? "hour" : "\(background.minutes / 60) hours")", systemImage: "arrow.clockwise")
            }
            ForEach(manifest.liveActivities, id: \.id) { activity in
                Label("Show “\(activity.title)” on the Lock Screen while it's going on", systemImage: "platter.filled.top.iphone")
            }
            if let space = gadget.dataSpace {
                Label("Share its data with everyone on “\(gadget.link.audience.capitalized)”", systemImage: "person.2")
                    .help(space.description)
            } else if Self.keepsData(manifest) {
                Label(account.isSignedIn ? "Keep its data in your account's private storage" : "Keep its data on this \(Device.noun) (and in your account once you sign in)",
                      systemImage: "externaldrive.badge.person.crop")
            }
            ForEach(manifest.lexicons.keys.sorted(), id: \.self) { nsid in
                switch manifest.lexicons[nsid]! {
                case .read: Label("Read public \(Self.recordName(nsid))", systemImage: "eye")
                case .write: Label("Keep \(Self.recordName(nsid)) in its private storage", systemImage: "tray.full")
                case .publish:
                    Toggle(isOn: Binding(get: { allowPublishing.contains(nsid) },
                                         set: { if $0 { allowPublishing.insert(nsid) } else { allowPublishing.remove(nsid) } })) {
                        Label("Publish \(Self.recordName(nsid)) as you, for anyone to see", systemImage: "megaphone")
                    }
                }
            }
        } header: {
            Text("It can")
        } footer: {
            Text(manifest.lexicons.values.contains(.publish)
                 ? "Publishing is off unless you turn it on; you can sign in again to allow it. A gadget can't change what it asks for without you seeing it again: updates show up here first."
                 : "A gadget can't change what it asks for without you seeing it again: updates show up here first.")
        }
        Section {
            Button(installed == nil ? "Install" : installed?.cid == gadget.cid ? "Installed" : "Update") {
                install(gadget)
            }
            .disabled(working || installed?.cid == gadget.cid)
            if working { ProgressView() }
        }
    }

    @ViewBuilder private func access(_ link: GadgetLink) -> some View {
        Section {
            if link.isInGroup {
                Text("\(account.name(link.repo)) made this gadget for a group you're not in. Members of the group can install it; joining happens in the group's own app.")
            } else {
                Text("\(account.name(link.did)) shared a gadget with the people on their “\(link.audience.capitalized)” list, and you're not on it yet.")
            }
            if link.isInGroup {
                EmptyView()
            } else if asked {
                Label("Asked. It shows up under Shared with You once they let you in.", systemImage: "paperplane")
            } else {
                TextField("Message (optional)", text: $message, axis: .vertical)
                Button("Ask for Access") {
                    working = true
                    Task {
                        defer { working = false }
                        do { try await account.requestAccess(link, message: message.isEmpty ? nil : message); asked = true }
                        catch { self.error = "\(error)" }
                    }
                }
                .disabled(working)
            }
        }
    }

    private func install(_ gadget: RemoteGadget) {
        working = true
        Task {
            defer { working = false }
            do {
                let app = try await account.install(gadget)
                // A public write needs its scope in the session: sign in again to add it.
                if await account.grantPublishing(app.id, allowPublishing.sorted()), let handle = account.handle ?? account.did {
                    do { try await account.signIn(handle, webAuth: webAuth) }
                    catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {}
                }
                onInstalled(app)
                dismiss()
            } catch {
                self.error = "\(error)"
            }
        }
    }

    /// Whether a gadget keeps data with `useCollection` (types of its own, or records of a lexicon).
    static func keepsData(_ manifest: MiniAppManifest) -> Bool {
        !manifest.data.isEmpty || manifest.lexicons.values.contains(.write)
    }

    /// "Bluesky posts" for app.bsky.feed.post; the NSID when there's no name for it.
    static func recordName(_ nsid: String) -> String {
        let names = [
            "app.bsky.feed.post": "Bluesky posts", "app.bsky.feed.like": "Bluesky likes", "app.bsky.feed.repost": "Bluesky reposts",
            "app.bsky.graph.follow": "Bluesky follows", "app.bsky.actor.profile": "Bluesky profiles",
            "community.lexicon.calendar.event": "calendar events", "community.lexicon.calendar.rsvp": "calendar RSVPs",
        ]
        return names[nsid] ?? "\(nsid) records"
    }

    static func describe(_ permission: GuestCapability) -> String {
        switch permission {
        case .notifications: "Send you notifications"
        case .location: "See your location while it's open"
        case .clipboard: "Read your clipboard"
        case .camera: "Use the camera"
        case .photos: "Save pictures to your photo library"
        case .contacts: "Read all your contacts"
        case .calendar: "Read your calendar"
        case .health: "Read and save Health data"
        case .microphone: "Use the microphone"
        case .speech: "Listen to what you say and turn it into text"
        case .multiplayer: "Connect to other people's phones in shared rooms"
        }
    }
}
