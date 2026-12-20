import AuthenticationServices
import SwiftJSXAtproto
import SwiftJSXHost
import SwiftUI

// MARK: Share (publish)

/// Sharing one of the user's gadgets: where it's shared now, then one place to share it
/// next. Everyone (public, listed on gadg.at), people the user picks (one of their
/// lists), or an atmosphere group they're in. One button does it; sharing again where
/// it already is updates it at the same link.
struct PublishView: View {
    let app: MiniApp
    @Bindable var account: GadgatAccount
    let storage: HostStorage
    /// Take the picture as soon as the sheet opens (automation).
    var takePicture = false
    /// An atmosphere group to share with, chosen already (an app made for it).
    var group: AtmosphereGroup?

    enum Destination: Hashable {
        case everyone
        case people
        case group(String)
    }

    @State private var destination: Destination?
    @State private var shot = PreviewShot()
    @State private var showShot = false
    /// The list of people it goes to: an existing one's name, or a new one's.
    @State private var list = ""
    @State private var newList = false
    @State private var people: [String] = []
    @State private var message = ""
    @State private var shareData = false
    @State private var working = false
    @State private var result: Shared?
    @State private var error: String?
    @State private var removing: Place?
    /// Where it's shared now (`GadgetMeta.published`), reloaded after each change.
    @State private var published: [GadgetVersion] = []
    @Environment(\.dismiss) private var dismiss
    @Environment(\.webAuthenticationSession) private var webAuth

    struct Shared {
        let link: GadgetLink
        let destination: Destination
        let title: String
        var undelivered: [String] = []
    }

    /// Somewhere it's shared now.
    struct Place: Identifiable {
        let version: GadgetVersion
        let link: GadgetLink
        var id: String { version.uri }
    }

    /// The groups it can go to: those with gadg.at set up.
    private var groups: [AtmosphereGroup] {
        var out = account.groups.filter { account.groupHasGadgets[$0.did] == true }
        if let group, !out.contains(where: { $0.did == group.did }) { out.append(group) }
        return out
    }

    private var places: [Place] {
        published.compactMap { version in version.link.map { Place(version: version, link: $0) } }
            .sorted { rank($0.link) < rank($1.link) }
    }
    private func rank(_ link: GadgetLink) -> Int { link.isPublic ? 0 : link.isInGroup ? 2 : 1 }

    private var chosenGroup: AtmosphereGroup? {
        guard case .group(let did) = destination else { return nil }
        return groups.first { $0.did == did }
    }

    /// Where it already is, for the chosen destination (sharing there again updates it).
    private var existing: Place? {
        switch destination {
        case .everyone: places.first { $0.link.isPublic }
        case .group(let did): places.first { $0.link.isInGroup && $0.link.did == did }
        case .people: places.first { !$0.link.isPublic && !$0.link.isInGroup && $0.link.audience == Gadgets.slug(list) }
        case nil: nil
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if let result {
                        done(result)
                    } else {
                        header
                        if !places.isEmpty { sharedNow }
                        destinations
                        if let destination { details(destination) }
                        asksFor
                        if let error {
                            Label(error, systemImage: "exclamationmark.triangle.fill")
                                .font(.footnote).foregroundStyle(.red)
                                .accessibilityIdentifier("shareError")
                        }
                    }
                }
                .padding(.horizontal, 18).padding(.top, 8).padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(DotGrid())
            .safeAreaInset(edge: .bottom) {
                if result == nil, destination != nil { shareButton }
            }
            .navigationTitle(result == nil ? "Share \(app.manifest.name)" : "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: result == nil ? .cancellationAction : .confirmationAction) {
                    Button(result == nil ? "Cancel" : "Done") { dismiss() }
                }
            }
            .onAppear(perform: appear)
            // Its own sheet: the gadget's navigation mustn't mix with this one's.
            .sheet(isPresented: $showShot, onDismiss: { shot.stop() }) {
                PreviewShotView(shot: shot, app: app, storage: storage)
            }
            .confirmationDialog(removing.map { "Stop sharing with \(title(of: $0.link))?" } ?? "", isPresented: Binding(
                get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible, presenting: removing) { place in
                Button("Stop Sharing", role: .destructive) { remove(place) }
            } message: { place in
                Text(place.link.isPublic
                     ? "It comes off gadg.at and the link stops working. People who installed it keep their copy, without updates."
                     : "The link stops working. People who installed it keep their copy, without updates.")
            }
        }
    }

    private func appear() {
        published = GadgetMeta.load(storage, app.id).published
        if takePicture { showShot = true }
        else if shot.picture == nil, let saved = try? Data(contentsOf: GadgetMeta.previewURL(storage, app.id)) { shot.picture = saved }
        if destination == nil, let group { destination = .group(group.did) }
        if list.isEmpty {
            list = account.audiences.first?.skey ?? "Friends"
            newList = account.audiences.isEmpty
        }
    }

    // MARK: The gadget

    private var header: some View {
        HStack(alignment: .center, spacing: 14) {
            AppIcon(icon: app.manifest.icon).frame(width: 60, height: 60)
            VStack(alignment: .leading, spacing: 3) {
                Text(app.manifest.name)
                    .font(.system(.title3, design: .rounded, weight: .bold))
                    .foregroundStyle(Brand.ink)
                if let description = app.manifest.description {
                    Text(description).font(.footnote).foregroundStyle(Brand.muted).lineLimit(2)
                }
                Text("Version \(app.manifest.version)").font(.caption).foregroundStyle(Brand.muted)
            }
            Spacer(minLength: 8)
            picture
        }
    }

    /// The picture people see before they install it: a fresh copy, none of the user's data.
    @ViewBuilder private var picture: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        if let data = shot.picture, let image = UIImage(data: data) {
            Menu {
                Button("Take a New Picture", systemImage: "camera") { showShot = true }
                Button("Don't Include a Picture", systemImage: "xmark", role: .destructive) { shot.picture = nil }
            } label: {
                Image(uiImage: image).resizable().scaledToFill()
                    .frame(width: 62, height: 112).clipShape(shape)
                    .overlay(shape.strokeBorder(Brand.ink, lineWidth: 2))
            }
            .accessibilityLabel("Picture")
            .accessibilityIdentifier("sharePicture")
        } else {
            Button { showShot = true } label: {
                VStack(spacing: 6) {
                    Image(systemName: "camera.fill").font(.title3)
                    Text("Add\nPicture").font(.caption2.weight(.semibold)).multilineTextAlignment(.center)
                }
                .foregroundStyle(Brand.muted)
                .frame(width: 62, height: 112)
                .overlay(shape.strokeBorder(Brand.muted, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("addPicture")
        }
    }

    // MARK: Where it is now

    private var sharedNow: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Shared With")
            VStack(spacing: 0) {
                ForEach(Array(places.enumerated()), id: \.element.id) { index, place in
                    if index > 0 { Divider().padding(.leading, 58) }
                    placeRow(place)
                }
            }
            .sticker(cornerRadius: 18, lift: 3, line: 2)
        }
    }

    private func placeRow(_ place: Place) -> some View {
        HStack(spacing: 12) {
            DestinationIcon(symbol: symbol(of: place.link), color: color(of: place.link), size: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text(title(of: place.link)).font(.subheadline.weight(.semibold)).foregroundStyle(Brand.ink)
                Text(subtitle(of: place.link)).font(.caption).foregroundStyle(Brand.muted).lineLimit(1)
            }
            Spacer(minLength: 4)
            ShareLink(item: place.link.url) { Image(systemName: "square.and.arrow.up").font(.body.weight(.semibold)) }
                .accessibilityLabel("Share Link")
            Menu {
                Button("Copy Link", systemImage: "doc.on.doc") { UIPasteboard.general.url = place.link.url }
                Button("Stop Sharing…", systemImage: "xmark.circle", role: .destructive) { removing = place }
            } label: {
                Image(systemName: "ellipsis.circle").font(.body.weight(.semibold)).frame(width: 30, height: 30)
            }
            .accessibilityLabel("More")
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sharedWith-\(place.link.isPublic ? "everyone" : place.link.audience)")
    }

    private func title(of link: GadgetLink) -> String {
        if link.isPublic { return "Everyone" }
        if link.isInGroup { return account.groups.first { $0.did == link.did }?.name ?? group?.name ?? "A group" }
        return link.audience.capitalized
    }

    private func subtitle(of link: GadgetLink) -> String {
        if link.isPublic { return "Listed on gadg.at" }
        if link.isInGroup { return "Everyone in the group" }
        let members = account.members[link.space] ?? []
        return members.isEmpty ? "Only you so far" : members.map(account.name).joined(separator: ", ")
    }

    private func symbol(of link: GadgetLink) -> String {
        link.isPublic ? "globe" : link.isInGroup ? "person.3.fill" : "person.2.fill"
    }

    private func color(of link: GadgetLink) -> Color {
        link.isPublic ? Brand.teal : link.isInGroup ? Brand.purple : Brand.orange
    }

    // MARK: Where it goes

    private var destinations: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(places.isEmpty ? "Who Gets It?" : "Share or Update")
            option(.everyone, symbol: "globe", color: Brand.teal, title: "Everyone",
                   detail: "Listed on gadg.at for anyone to find and install.",
                   shared: places.contains { $0.link.isPublic })
            option(.people, symbol: "person.2.fill", color: Brand.orange, title: "People I Choose",
                   detail: "Only the people you add. Anyone else with the link can ask you.",
                   shared: places.contains { !$0.link.isPublic && !$0.link.isInGroup })
            ForEach(groups) { group in
                option(.group(group.did), symbol: "person.3.fill", color: Brand.purple, title: group.name,
                       detail: "Everyone in the group, and only them.",
                       shared: places.contains { $0.link.isInGroup && $0.link.did == group.did })
            }
        }
    }

    private func option(_ value: Destination, symbol: String, color: Color, title: String, detail: String, shared: Bool) -> some View {
        let selected = destination == value
        return Button {
            withAnimation(.snappy(duration: 0.2)) { destination = value }
            error = nil
        } label: {
            HStack(spacing: 12) {
                DestinationIcon(symbol: symbol, color: color, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(title).font(.system(.headline, design: .rounded)).foregroundStyle(Brand.ink)
                        if shared {
                            Text("Shared").font(.caption2.weight(.bold)).foregroundStyle(Brand.onColor)
                                .padding(.horizontal, 6).padding(.vertical, 2).background(Brand.lime, in: Capsule())
                        }
                    }
                    Text(detail).font(.footnote).foregroundStyle(Brand.muted).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 4)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(selected ? Brand.onColor : Brand.muted.opacity(0.5), selected ? color : .clear)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .sticker(cornerRadius: 18, fill: selected ? color.opacity(0.16).compositeOver(Brand.card) : Brand.card, lift: selected ? 4 : 3, line: selected ? 2.5 : 2)
        }
        .buttonStyle(.sticker)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("destination-\(accessibilityName(value))")
    }

    private func accessibilityName(_ value: Destination) -> String {
        switch value {
        case .everyone: "everyone"
        case .people: "people"
        case .group(let did): did
        }
    }

    @ViewBuilder private func details(_ destination: Destination) -> some View {
        switch destination {
        case .everyone: everyoneDetails
        case .people: peopleDetails
        case .group(let did): groupDetails(groups.first { $0.did == did })
        }
    }

    private var everyoneDetails: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label {
                Text("Its name, picture and code will be public, under \(account.handle.map { "@\($0)" } ?? "your account").")
            } icon: { Image(systemName: "eye") }
            Label("Each person who installs it keeps their own data. None of yours goes with it.", systemImage: "lock")
            Label("You can stop sharing it any time.", systemImage: "arrow.uturn.backward")
            if shot.picture == nil {
                Button { showShot = true } label: {
                    Label("Add a picture so people can see what it is", systemImage: "camera.fill")
                        .font(.subheadline.weight(.semibold))
                }
                .padding(.top, 2)
            }
        }
        .font(.subheadline)
        .foregroundStyle(Brand.ink)
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .sticker(cornerRadius: 18, lift: 3, line: 2)
        .transition(.opacity)
    }

    private var peopleDetails: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Text("List").font(.caption.weight(.semibold)).foregroundStyle(Brand.muted).textCase(.uppercase)
                if account.audiences.isEmpty || newList {
                    HStack {
                        TextField("Name it: Friends, Family…", text: $list)
                            .textFieldStyle(.roundedBorder)
                            .accessibilityIdentifier("listName")
                        if !account.audiences.isEmpty {
                            Button("Cancel") { newList = false; list = account.audiences.first?.skey ?? "" }
                                .font(.subheadline)
                        }
                    }
                } else {
                    Menu {
                        Picker("List", selection: $list) {
                            ForEach(account.audiences, id: \.self) { Text($0.skey.capitalized).tag($0.skey) }
                        }
                        Button("New List…", systemImage: "plus") { newList = true; list = "" }
                    } label: {
                        HStack {
                            Text(list.capitalized).font(.headline).foregroundStyle(Brand.ink)
                            Image(systemName: "chevron.up.chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(Brand.muted)
                            Spacer()
                        }
                    }
                    .accessibilityIdentifier("listPicker")
                    let members = account.audiences.first { $0.skey == list }.flatMap { account.members[$0] } ?? []
                    Text(members.isEmpty ? "No one's on it yet." : "Already on it: " + members.map(account.name).joined(separator: ", "))
                        .font(.footnote).foregroundStyle(Brand.muted)
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                Text(people.isEmpty && !account.audiences.contains(where: { $0.skey == list }) ? "Add People" : "Add More People")
                    .font(.caption.weight(.semibold)).foregroundStyle(Brand.muted).textCase(.uppercase)
                PeopleField(account: account, people: $people)
                NavigationLink {
                    FollowPicker(account: account, people: $people)
                } label: {
                    Label("Choose from People You Follow", systemImage: "person.crop.circle.badge.plus").font(.subheadline.weight(.semibold))
                }
            }
            Divider()
            TextField("Add a message (optional)", text: $message, axis: .vertical)
                .lineLimit(1...4)
                .accessibilityIdentifier("shareMessage")
            dataToggle(everyoneIn: "the list")
            Text("Everyone on a list gets every gadget you share with it.")
                .font(.footnote).foregroundStyle(Brand.muted)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .sticker(cornerRadius: 18, lift: 3, line: 2)
        .transition(.opacity)
    }

    private func groupDetails(_ group: AtmosphereGroup?) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("It shows up on \(group?.name ?? "the group")'s page, and only members can install it: it's kept in the group's own space.",
                  systemImage: "person.3")
                .font(.subheadline).foregroundStyle(Brand.ink)
            dataToggle(everyoneIn: group?.name ?? "the group")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .sticker(cornerRadius: 18, lift: 3, line: 2)
        .transition(.opacity)
    }

    @ViewBuilder private func dataToggle(everyoneIn who: String) -> some View {
        if GadgetSheet.keepsData(app.manifest) {
            Toggle(isOn: $shareData) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Share its data").font(.subheadline.weight(.semibold))
                    Text(shareData
                         ? "Everyone in \(who) sees and edits the same \(app.manifest.name) data, starting with yours."
                         : "Each person keeps their own \(app.manifest.name) data.")
                        .font(.footnote).foregroundStyle(Brand.muted)
                }
            }
            .accessibilityIdentifier("shareData")
        }
    }

    /// What people see it ask for before they install it.
    private var asksFor: some View {
        let access = app.manifest.permissions.map { GadgetSheet.describe($0) } + app.manifest.network.map { "Go online to \($0)" }
        return Label {
            Text(access.isEmpty ? "People will see it asks for nothing: it stays on their phone and can't go online."
                 : "People will see what it asks for first: \(access.joined(separator: "; ").lowercased()).")
        } icon: {
            Image(systemName: access.isEmpty ? "lock" : "hand.raised")
        }
        .font(.footnote).foregroundStyle(Brand.muted)
    }

    // MARK: Sharing

    private var buttonTitle: String {
        if existing != nil && (destination != .people || people.isEmpty) { return "Update" }
        switch destination {
        case .everyone: return "Share with Everyone"
        case .people:
            if people.isEmpty { return "Share with \(list.trimmingCharacters(in: .whitespaces).capitalized)" }
            return people.count == 1 ? "Share with 1 Person" : "Share with \(people.count) People"
        case .group: return "Share with \(chosenGroup?.name ?? "the Group")"
        case nil: return "Share"
        }
    }

    private var canShare: Bool {
        guard !working else { return false }
        if destination == .people { return !list.trimmingCharacters(in: .whitespaces).isEmpty }
        return true
    }

    private var shareButton: some View {
        Button(action: share) {
            PillLabel(title: working ? "Sharing…" : buttonTitle, systemImage: working ? nil : "paperplane.fill",
                      color: canShare ? Brand.pink : Brand.muted.opacity(0.4))
                .overlay(alignment: .leading) { if working { ProgressView().padding(.leading, 22) } }
        }
        .buttonStyle(.sticker)
        .disabled(!canShare)
        .padding(.horizontal, 18).padding(.top, 10).padding(.bottom, 6)
        .background(.bar)
        .accessibilityIdentifier("share")
    }

    private func share() {
        guard let destination else { return }
        working = true
        error = nil
        let preview = shot.picture
        Task {
            defer { working = false }
            do {
                switch destination {
                case .everyone:
                    // The first time, the session needs the scope to write public gadgets.
                    if await account.publicPublishingNeedsSignIn() {
                        guard let handle = account.handle ?? account.did else { throw URLError(.userAuthenticationRequired) }
                        do { try await account.signIn(handle, webAuth: webAuth) }
                        catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
                            self.error = "To share with everyone, allow gadg.at to publish gadgets to your account when you sign in."
                            return
                        }
                    }
                    let link = try await account.publishPublicly(app, preview: preview)
                    result = Shared(link: link, destination: destination, title: "Everyone")
                case .people:
                    let name = list.trimmingCharacters(in: .whitespaces)
                    let (link, undelivered) = try await account.publish(app, audienceName: name, people: people,
                                                                        message: message.isEmpty ? nil : message,
                                                                        preview: preview, shareData: shareData)
                    result = Shared(link: link, destination: destination, title: name.capitalized, undelivered: undelivered)
                case .group:
                    guard let chosenGroup else { return }
                    let link = try await account.publish(app, to: chosenGroup, preview: preview, shareData: shareData)
                    result = Shared(link: link, destination: destination, title: chosenGroup.name)
                }
            } catch {
                self.error = "Couldn't share it: \(error)"
            }
            published = GadgetMeta.load(storage, app.id).published
        }
    }

    private func remove(_ place: Place) {
        working = true
        error = nil
        Task {
            defer { working = false }
            do { try await account.unpublish(app, place.version) }
            catch { self.error = "Couldn't stop sharing it: \(error)" }
            removing = nil
            withAnimation(.snappy) { published = GadgetMeta.load(storage, app.id).published }
        }
    }

    // MARK: Done

    private func done(_ shared: Shared) -> some View {
        VStack(spacing: 18) {
            DestinationIcon(symbol: "checkmark", color: Brand.lime, size: 76)
                .padding(.top, 28)
            VStack(spacing: 6) {
                Text(shared.destination == .everyone ? "\(app.manifest.name) is on gadg.at" : "Shared with \(shared.title)")
                    .font(.system(.title2, design: .rounded, weight: .bold))
                    .foregroundStyle(Brand.ink)
                    .multilineTextAlignment(.center)
                Text(doneDetail(shared)).font(.subheadline).foregroundStyle(Brand.muted).multilineTextAlignment(.center)
            }
            VStack(spacing: 12) {
                Text(shared.link.url.absoluteString)
                    .font(.footnote.monospaced()).foregroundStyle(Brand.ink)
                    .lineLimit(2).truncationMode(.middle).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("sharedLink")
                HStack(spacing: 12) {
                    ShareLink(item: shared.link.url) {
                        PillLabel(title: "Send Link", systemImage: "square.and.arrow.up", color: Brand.pink)
                    }
                    .buttonStyle(.sticker)
                    Button { UIPasteboard.general.url = shared.link.url } label: {
                        PillLabel(title: "Copy", systemImage: "doc.on.doc", color: Brand.yellow)
                    }
                    .buttonStyle(.sticker)
                    .frame(maxWidth: 140)
                }
            }
            .padding(16)
            .sticker(cornerRadius: 18, lift: 3, line: 2)
            if !shared.undelivered.isEmpty {
                Label("\(shared.undelivered.joined(separator: ", ")) haven't used gadg.at yet, so they didn't get a notice. They're on the list: send them the link.",
                      systemImage: "info.circle")
                    .font(.footnote).foregroundStyle(Brand.muted)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func doneDetail(_ shared: Shared) -> String {
        switch shared.destination {
        case .everyone: "Anyone can find it on gadg.at, and the link opens it in the app."
        case .people: "Everyone on the list can install it. Anyone else who opens the link can ask you to add them."
        case .group: "Everyone in \(shared.title) finds it on the group's page."
        }
    }
}

/// A destination's symbol on a colored sticker disc.
struct DestinationIcon: View {
    let symbol: String
    let color: Color
    var size: CGFloat = 40

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.42, weight: .bold))
            .foregroundStyle(color.glyph)
            .frame(width: size, height: size)
            .background(color, in: Circle())
            .overlay(Circle().strokeBorder(Brand.ink, lineWidth: size > 50 ? 2.5 : 2))
            .accessibilityHidden(true)
    }
}

private extension Color {
    /// This color (translucent) laid over `base`, made opaque, for a sticker's face.
    func compositeOver(_ base: Color) -> Color {
        Color(UIColor { traits in
            let top = UIColor(self).resolvedColor(with: traits), bottom = UIColor(base).resolvedColor(with: traits)
            var (r1, g1, b1, a1): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
            var (r2, g2, b2, a2): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
            top.getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
            bottom.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
            return UIColor(red: r1 * a1 + r2 * (1 - a1), green: g1 * a1 + g2 * (1 - a1), blue: b1 * a1 + b2 * (1 - a1), alpha: 1)
        })
    }
}

// MARK: People

/// The people a gadget is shared with: chips, and a field to add someone by handle
/// (checked as it's added, so a typo shows up now rather than when sharing).
struct PeopleField: View {
    @Bindable var account: GadgatAccount
    @Binding var people: [String]
    @State private var text = ""
    @State private var checking = false
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !people.isEmpty {
                ChipFlow(spacing: 6) {
                    ForEach(people, id: \.self) { handle in
                        Button { people.removeAll { $0 == handle } } label: {
                            HStack(spacing: 4) {
                                Text("@\(handle)").lineLimit(1)
                                Image(systemName: "xmark.circle.fill").foregroundStyle(Brand.muted)
                            }
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Brand.ink)
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(Brand.butter, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Remove @\(handle)")
                    }
                }
            }
            HStack {
                TextField("friend.bsky.social", text: $text)
                    .textFieldStyle(.roundedBorder)
                    .textContentType(.username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .submitLabel(.done)
                    .onSubmit(add)
                    .accessibilityIdentifier("addPerson")
                if checking { ProgressView() } else if !text.isEmpty { Button("Add", action: add).font(.subheadline.weight(.semibold)) }
            }
            if let problem { Text(problem).font(.footnote).foregroundStyle(.red) }
        }
    }

    private func add() {
        // Pasted lists work too: "a.bsky.social, b.bsky.social".
        let handles = text.split(whereSeparator: { ", \n".contains($0) })
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "@ ")).lowercased() }
            .filter { !$0.isEmpty && !people.contains($0) }
        guard !handles.isEmpty else { text = ""; return }
        checking = true
        problem = nil
        Task {
            defer { checking = false }
            var missing: [String] = []
            for handle in handles {
                var found = IdentityResolver.isDID(handle)
                if !found { found = (try? await account.resolver.resolveDID(handle)) != nil }
                if found { people.append(handle) } else { missing.append(handle) }
            }
            text = missing.joined(separator: ", ")
            if !missing.isEmpty { problem = "Couldn't find \(missing.map { "@\($0)" }.joined(separator: ", ")). Check the spelling?" }
        }
    }
}

/// Lays chips out in rows, wrapping.
struct ChipFlow: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews)
        return CGSize(width: rows.map(\.width).max() ?? 0, height: rows.last.map { $0.y + $0.height } ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for row in arrange(width: bounds.width, subviews) {
            var x = bounds.minX
            for index in row.items {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: bounds.minY + row.y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
        }
    }

    private struct Row { var items: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0; var y: CGFloat = 0 }

    private func arrange(width: CGFloat, _ subviews: Subviews) -> [Row] {
        var rows = [Row()]
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            if !rows[rows.count - 1].items.isEmpty, rows[rows.count - 1].width + spacing + size.width > width {
                rows.append(Row(y: rows[rows.count - 1].y + rows[rows.count - 1].height + spacing))
            }
            var row = rows[rows.count - 1]
            row.width += (row.items.isEmpty ? 0 : spacing) + min(size.width, width)
            row.height = max(row.height, size.height)
            row.items.append(index)
            rows[rows.count - 1] = row
        }
        return rows
    }
}

/// Picks people from the accounts the user follows; the choice is their handles.
struct FollowPicker: View {
    @Bindable var account: GadgatAccount
    @Binding var people: [String]
    @State private var search = ""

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
                            if people.contains(person.handle.lowercased()) { Image(systemName: "checkmark").foregroundStyle(.tint) }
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
        let handle = person.handle.lowercased()
        if let i = people.firstIndex(of: handle) { people.remove(at: i) } else { people.append(handle) }
    }
}
