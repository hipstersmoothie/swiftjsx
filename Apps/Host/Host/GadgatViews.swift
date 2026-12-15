import AuthenticationServices
import SwiftJSX
import SwiftJSXAtproto
import SwiftJSXHost
import SwiftUI

// MARK: Account

struct AccountView: View {
    @Bindable var account: GadgatAccount
    @Environment(\.webAuthenticationSession) private var webAuth
    @Environment(\.dismiss) private var dismiss
    @State private var handle = ""
    @State private var signingIn = false

    var body: some View {
        NavigationStack {
            Form {
                if account.isSignedIn { signedIn } else { signedOut }
            }
            .navigationTitle("Account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .refreshable { await account.refresh() }
        }
    }

    @ViewBuilder private var signedOut: some View {
        Section {
            TextField("you.bsky.social", text: $handle)
                .textContentType(.username)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .onSubmit(signIn)
            Button(action: signIn) {
                HStack {
                    Text("Sign In")
                    if signingIn { Spacer(); ProgressView() }
                }
            }
            .disabled(handle.isEmpty || signingIn)
        } header: {
            Text("Your atproto handle")
        } footer: {
            Text("A Bluesky account works. Your gadgets are kept in your own account's storage, shared only with the people you pick.")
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
                let pending = try await account.startLogin(handle)
                let callback = try await webAuth.authenticate(using: pending.authorizationURL, callback: .customScheme("at.gadg"),
                                                              preferredBrowserSession: nil, additionalHeaderFields: [:])
                try await account.finishLogin(pending, callback: callback)
            } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
                return
            } catch {
                account.error = "\(error)"
            }
        }
    }

    @ViewBuilder private var signedIn: some View {
        Section {
            LabeledContent("Signed in as", value: account.handle.map { "@\($0)" } ?? account.did ?? "")
        }
        Section("Asking for access") {
            if account.requests.isEmpty {
                Text("No requests").foregroundStyle(.secondary)
            }
            ForEach(account.requests) { request in
                VStack(alignment: .leading, spacing: 6) {
                    Text("\(account.name(request.author)) wants to see “\(request.space.skey)”").font(.subheadline)
                    if let message = request.message { Text(message).font(.footnote).foregroundStyle(.secondary) }
                    HStack {
                        Button("Let In") { Task { await account.approve(request) } }.buttonStyle(.borderedProminent)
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
                Text("Publish a gadget to start one.").foregroundStyle(.secondary)
            }
            ForEach(account.audiences, id: \.self) { audience in
                VStack(alignment: .leading, spacing: 2) {
                    Text(audience.skey).font(.subheadline.bold())
                    let people = account.members[audience] ?? []
                    Text(people.isEmpty ? "Only you" : people.map(account.name).joined(separator: ", "))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("Who sees your gadgets")
        } footer: {
            Text("Everyone in a group sees every gadget you publish to it. Gadgets are stored in your account, not encrypted: whoever runs your account's server could read them.")
        }
        if let error = account.error {
            Section { Text(error).foregroundStyle(.red).font(.footnote) }
        }
        Section {
            Button("Sign Out", role: .destructive) { Task { await account.logout() } }
        }
    }
}

// MARK: Publish

struct PublishView: View {
    let app: MiniApp
    @Bindable var account: GadgatAccount
    var preview: Data?
    @Environment(\.dismiss) private var dismiss
    @State private var audience = "Friends"
    @State private var people = ""
    @State private var message = ""
    @State private var includePreview = false
    @State private var working = false
    @State private var result: (link: GadgetLink, undelivered: [String])?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                if let result {
                    Section {
                        Label("Published", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        ShareLink(item: result.link.url) { Label("Share Link", systemImage: "square.and.arrow.up") }
                        Text(result.link.url.absoluteString).font(.footnote.monospaced()).textSelection(.enabled)
                    } footer: {
                        Text("The link only works for people in “\(audience)”. Anyone else who opens it can ask you to let them in.")
                    }
                    if !result.undelivered.isEmpty {
                        Section {
                            Text("\(result.undelivered.joined(separator: ", ")) haven't used gadg.at yet, so they didn't get a notice. They're in; send them the link.")
                                .font(.footnote)
                        }
                    }
                } else {
                    form
                }
            }
            .navigationTitle("Publish \(app.manifest.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(result == nil ? "Cancel" : "Done") { dismiss() } }
                if result == nil {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Publish", action: publish).disabled(working || audience.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
        }
    }

    @ViewBuilder private var form: some View {
        Section {
            TextField("Group", text: $audience)
            if !account.audiences.isEmpty {
                Picker("Existing", selection: $audience) {
                    ForEach(account.audiences, id: \.self) { Text($0.skey).tag($0.skey) }
                    if !account.audiences.map(\.skey).contains(audience) { Text("New: \(audience)").tag(audience) }
                }
            }
        } header: {
            Text("Publish to")
        } footer: {
            Text("Everyone in the group sees every gadget in it.")
        }
        Section {
            TextField("friend.bsky.social, other.bsky.social", text: $people, axis: .vertical)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            NavigationLink("Choose from People You Follow") { FollowPicker(account: account, people: $people) }
            TextField("Message (optional)", text: $message, axis: .vertical)
        } header: {
            Text("Add people")
        }
        if let preview, let image = UIImage(data: preview) {
            Section {
                Toggle("Include this picture", isOn: $includePreview)
                if includePreview {
                    Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 280).clipShape(RoundedRectangle(cornerRadius: 12))
                }
            } footer: {
                Text("It's what was on screen the last time you opened \(app.manifest.name), so it may show your own data.")
            }
        }
        Section {
            let access = app.manifest.permissions.map(\.rawValue) + app.manifest.network
            LabeledContent("Asks for", value: access.isEmpty ? "Nothing" : access.joined(separator: ", "))
            if working { ProgressView() }
            if let error { Text(error).foregroundStyle(.red).font(.footnote) }
        }
    }

    private func publish() {
        working = true
        error = nil
        Task {
            defer { working = false }
            do {
                let handles = people.split(whereSeparator: { ", \n".contains($0) }).map(String.init)
                result = try await account.publish(app, audienceName: audience, people: handles, message: message.isEmpty ? nil : message,
                                                   preview: includePreview ? preview : nil)
            } catch {
                self.error = "\(error)"
            }
        }
    }
}

/// Picks people from the accounts the user follows; the choice is the handles in `people`.
struct FollowPicker: View {
    @Bindable var account: GadgatAccount
    @Binding var people: String
    @State private var search = ""

    private var chosen: [String] { people.split(whereSeparator: { ", \n".contains($0) }).map { $0.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "@")) } }

    var body: some View {
        List {
            if let follows = account.follows {
                if follows.isEmpty { Text("No one to show.").foregroundStyle(.secondary) }
                ForEach(follows.filter(matches)) { person in
                    Button { toggle(person) } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(person.displayName ?? person.handle).foregroundStyle(.primary)
                                Text("@\(person.handle)").font(.footnote).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if chosen.contains(person.handle.lowercased()) { Image(systemName: "checkmark").foregroundStyle(.tint) }
                        }
                    }
                }
            } else {
                ProgressView()
            }
        }
        .searchable(text: $search)
        .navigationTitle("People You Follow")
        .task { await account.loadFollows() }
    }

    private func matches(_ person: Follows.Person) -> Bool {
        search.isEmpty || person.handle.localizedCaseInsensitiveContains(search) || (person.displayName ?? "").localizedCaseInsensitiveContains(search)
    }

    private func toggle(_ person: Follows.Person) {
        var list = chosen
        if let i = list.firstIndex(of: person.handle.lowercased()) { list.remove(at: i) } else { list.append(person.handle) }
        people = list.joined(separator: ", ")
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
    @State private var state: GadgatAccount.LinkState?
    @State private var preview: UIImage?
    @State private var working = false
    @State private var asked = false
    @State private var message = ""
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                if !account.isSignedIn {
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
            }
            .navigationTitle("Gadget")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .task { await load() }
        }
    }

    private func load() async {
        switch subject {
        case .gadget(let gadget): state = .gadget(gadget)
        case .link(let link):
            do { state = try await account.lookup(link) } catch { self.error = "\(error)" }
        }
        if case .gadget(let gadget)? = state, let data = await account.gadgets?.preview(gadget) { preview = UIImage(data: data) }
    }

    @ViewBuilder private func details(_ gadget: RemoteGadget) -> some View {
        let manifest = gadget.manifest
        let installed = GadgetMeta.load(account.storage, gadget.installID).installedFrom
        Section {
            HStack(spacing: 12) {
                AppIcon(icon: manifest.icon).frame(width: 56, height: 56)
                VStack(alignment: .leading) {
                    Text(manifest.name).font(.headline)
                    Text("by \(account.name(gadget.link.did)) · v\(manifest.version)").font(.footnote).foregroundStyle(.secondary)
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
                Label("Nothing: it stays on this phone and can't go online", systemImage: "lock")
            }
            ForEach(manifest.permissions, id: \.self) { permission in
                Label(Self.describe(permission), systemImage: "hand.raised")
            }
            ForEach(manifest.network, id: \.self) { host in
                Label("Go online to \(host)", systemImage: "network")
            }
        } header: {
            Text("It can")
        } footer: {
            Text("A gadget can't change what it asks for without you seeing it again: updates show up here first.")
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
            Text("\(account.name(link.did)) shared a gadget with the group “\(link.audience)”, and you're not in it yet.")
            if asked {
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
                onInstalled(app)
                dismiss()
            } catch {
                self.error = "\(error)"
            }
        }
    }

    static func describe(_ permission: GuestCapability) -> String {
        switch permission {
        case .notifications: "Send you notifications"
        case .location: "See your location while it's open"
        case .clipboard: "Read your clipboard"
        }
    }
}
