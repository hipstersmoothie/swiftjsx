import SwiftJSX
import SwiftJSXAtproto
import SwiftJSXHost
import SwiftUI

// Atmosphere groups in the host: a row of the user's groups in the library, and each
// group's page (its banner, picture, name and what it says about itself, the gadgets its
// members made for it, and who's in it), with "Make a Gadget for <group>".

/// The library's row of groups.
struct GroupsRow: View {
    @Bindable var library: Library

    private var account: GadgatAccount { library.account }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionTitle("Groups")
            if account.groupsNeedSignIn {
                Button { library.showAccount = true } label: {
                    Label("Sign in again to see your groups", systemImage: "person.3")
                        .font(.system(.subheadline, design: .rounded, weight: .semibold))
                        .foregroundStyle(Brand.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                        .sticker(cornerRadius: 18)
                }
                .buttonStyle(.sticker)
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: 12) {
                        ForEach(account.groups) { group in
                            NavigationLink(value: group) { GroupCard(group: group, account: account) }
                                .buttonStyle(.sticker)
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .scrollClipDisabled()
            }
        }
    }
}

/// A group in the row: its banner (or its color), picture and name.
struct GroupCard: View {
    let group: AtmosphereGroup
    let account: GadgatAccount

    var body: some View {
        GroupBanner(group: group, account: account)
            .frame(width: 220, height: 124)
            .overlay(alignment: .topTrailing) {
                FacePile(dids: (account.groupMembers[group.did] ?? []).map(\.did), account: account).padding(8)
            }
            .overlay(alignment: .bottomLeading) {
                HStack(spacing: 8) {
                    GroupAvatar(group: group, account: account).frame(width: 34, height: 34)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(group.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                        let count = account.groupGadgets[group.did]?.count ?? 0
                        Text(count == 1 ? "1 gadget" : "\(count) gadgets").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .padding(8)
                .background(.regularMaterial)
            }
            .sticker(cornerRadius: 18)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("group-\(group.did)")
    }
}

/// The group's banner picture, or a gradient in its own color while there's none.
struct GroupBanner: View {
    let group: AtmosphereGroup
    let account: GadgatAccount

    var body: some View {
        // The picture fills whatever size it's given, without setting that size.
        LinearGradient(colors: [group.color, group.color.opacity(0.6)], startPoint: .topLeading, endPoint: .bottomTrailing)
            .overlay {
                if let cid = group.profile.banner, let image = account.groupImages[cid] {
                    Image(uiImage: image).resizable().scaledToFill()
                }
            }
            .clipped()
        .task(id: group.profile.banner) {
            if let cid = group.profile.banner { await account.loadImage(group, cid: cid) }
        }
    }
}

/// The group's picture in a circle, or its initials.
struct GroupAvatar: View {
    let group: AtmosphereGroup
    let account: GadgatAccount

    var body: some View {
        Circle()
            .fill(group.color.gradient)
            .overlay {
                if let cid = group.profile.avatar, let image = account.groupImages[cid] {
                    Image(uiImage: image).resizable().scaledToFill().clipShape(Circle())
                } else {
                    Text(group.initials).font(.system(size: 14, weight: .bold)).foregroundStyle(.white).minimumScaleFactor(0.5).padding(4)
                }
            }
            .overlay(Circle().strokeBorder(.background, lineWidth: 2))
            .task(id: group.profile.avatar) {
                if let cid = group.profile.avatar { await account.loadImage(group, cid: cid) }
            }
    }
}

/// Someone's profile picture in a circle, or their initial on a color of their own.
struct PersonAvatar: View {
    let did: String
    let account: GadgatAccount

    var body: some View {
        if let image = account.pictures[did] {
            Image(uiImage: image).resizable().scaledToFill().clipShape(Circle())
                .accessibilityIdentifier("avatar-picture")
        } else {
            Circle().fill(color.gradient)
                .overlay {
                    Text(initial).font(.system(size: 100, weight: .semibold)).minimumScaleFactor(0.01).foregroundStyle(.white).padding(6)
                }
        }
    }

    private var initial: String {
        let name = account.profiles[did]?.displayName ?? account.handles[did] ?? ""
        return name.first.map { String($0).uppercased() } ?? "?"
    }

    private var color: Color {
        let hash = did.unicodeScalars.reduce(UInt64(5381)) { ($0 &* 33) ^ UInt64($1.value) }
        return Color(hue: Double(hash % 360) / 360, saturation: 0.45, brightness: 0.75)
    }
}

/// A few people's pictures, overlapping, and how many more there are.
struct FacePile: View {
    let dids: [String]
    let account: GadgatAccount
    var size: CGFloat = 24
    var limit = 4

    var body: some View {
        if !dids.isEmpty {
            HStack(spacing: -size * 0.3) {
                // People with pictures first.
                ForEach(shown, id: \.self) { did in
                    PersonAvatar(did: did, account: account).frame(width: size, height: size)
                        .overlay(Circle().strokeBorder(.background, lineWidth: 1.5))
                }
                if dids.count > limit {
                    Text("+\(dids.count - limit)").font(.system(size: size * 0.4, weight: .semibold))
                        .frame(minWidth: size, minHeight: size).padding(.horizontal, 2)
                        .background(.regularMaterial, in: Capsule())
                }
            }
            .accessibilityHidden(true)
        }
    }

    private var shown: [String] {
        Array(dids.sorted { (account.pictures[$0] == nil ? 1 : 0) < (account.pictures[$1] == nil ? 1 : 0) }.prefix(limit))
    }
}

/// A group's page.
struct GroupView: View {
    let group: AtmosphereGroup
    @Bindable var library: Library
    @Environment(\.openURL) private var openURL

    private var account: GadgatAccount { library.account }
    private var gadgets: [RemoteGadget] { account.groupGadgets[group.did] ?? [] }
    private var members: [GroupMember] { account.groupMembers[group.did] ?? [] }
    private var isSetUp: Bool { account.groupHasGadgets[group.did] == true }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                GroupBanner(group: group, account: account)
                    .frame(height: 190)
                    .frame(maxWidth: .infinity)
                    .clipped()
                GroupAvatar(group: group, account: account)
                    .frame(width: 92, height: 92)
                    .overlay(Circle().strokeBorder(.background, lineWidth: 4))
                    .padding(.leading, 20)
                    .padding(.top, -46)
                about.padding(.horizontal, 20).padding(.top, 10)
                Button {
                    library.create(for: group)
                } label: {
                    Label(group.name.count <= 18 ? "Make a Gadget for \(group.name)" : "Make a Gadget for the Group", systemImage: "sparkles")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .padding(.horizontal, 20)
                .padding(.top, 18)
                gadgetsSection.padding(.horizontal, 20).padding(.top, 28)
                membersSection.padding(.horizontal, 20).padding(.top, 28).padding(.bottom, 32)
            }
        }
        .ignoresSafeArea(edges: .top)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .refreshable { await account.refreshGroups() }
    }

    @ViewBuilder private var about: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(group.name).font(.title.bold())
                if let handle = group.handle { Text("@\(handle)").font(.subheadline).foregroundStyle(.secondary) }
            }
            if let description = group.profile.description {
                Text(description).font(.body)
            }
            if !group.profile.topics.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        ForEach(group.profile.topics, id: \.self) { topic in
                            Text(topic).font(.caption.weight(.medium))
                                .padding(.horizontal, 10).padding(.vertical, 5)
                                .background(group.color.opacity(0.15), in: Capsule())
                                .foregroundStyle(group.color)
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
            let facts = facts
            if !facts.isEmpty {
                HStack(spacing: 14) {
                    ForEach(facts, id: \.text) { fact in
                        Label(fact.text, systemImage: fact.symbol).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
            let links = group.profile.allLinks
            if !links.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(links, id: \.url) { link in
                        if let url = URL(string: link.url) {
                            Button { openURL(url) } label: {
                                Label(link.title ?? url.host() ?? link.url, systemImage: "link").font(.subheadline)
                            }
                        }
                    }
                }
            }
        }
    }

    private var facts: [(text: String, symbol: String)] {
        var out: [(String, String)] = []
        if let location = group.profile.location { out.append((location, "mappin.and.ellipse")) }
        if group.profile.online { out.append(("Online", "globe")) }
        if !members.isEmpty { out.append((members.count == 1 ? "1 member" : "\(members.count) members", "person.2")) }
        return out
    }

    @ViewBuilder private var gadgetsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Gadgets").font(.title3.bold())
            if !isSetUp {
                VStack(alignment: .leading, spacing: 6) {
                    Label("gadg.at isn't set up in this group yet", systemImage: "square.grid.2x2").font(.subheadline.weight(.semibold))
                    Text(account.isAdmin(group)
                         ? AtmosphereGroups.setupInstructions(group)
                         : "Ask an admin of \(group.name) to add gadg.at, and the gadgets members make for it show up here.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            } else if gadgets.isEmpty {
                Text("No gadgets yet. Make the first one for \(group.name).").font(.subheadline).foregroundStyle(.secondary)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 76, maximum: 96), spacing: 16, alignment: .top)], spacing: 20) {
                    ForEach(gadgets, id: \.link) { gadget in
                        Button { open(gadget) } label: {
                            VStack(spacing: 6) {
                                AppIcon(icon: gadget.manifest.icon).frame(width: 64, height: 64)
                                    .overlay(alignment: .bottomTrailing) {
                                        if installed(gadget) == nil {
                                            Image(systemName: "arrow.down.circle.fill").foregroundStyle(.white, .blue).font(.title3).offset(x: 4, y: 4)
                                        }
                                    }
                                Text(gadget.manifest.name).font(.caption).lineLimit(1)
                                HStack(spacing: 3) {
                                    PersonAvatar(did: gadget.link.repo, account: account).frame(width: 14, height: 14)
                                    Text(account.displayName(gadget.link.repo)).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("group-gadget-\(gadget.link.rkey)")
                        .contextMenu {
                            Button("Report…", systemImage: "exclamationmark.bubble") { openURL(Report.mail(name: gadget.manifest.name, url: gadget.link.url)) }
                            if gadget.link.repo != account.did {
                                Button("Block \(account.name(gadget.link.repo))", systemImage: "hand.raised", role: .destructive) {
                                    Task { await account.block(gadget.link.repo) }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private var membersSection: some View {
        if !members.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Members").font(.title3.bold())
                ForEach(members.prefix(30)) { member in
                    HStack(spacing: 10) {
                        PersonAvatar(did: member.did, account: account).frame(width: 40, height: 40)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(account.displayName(member.did)).lineLimit(1)
                            if account.profiles[member.did]?.displayName != nil, account.handles[member.did] != nil {
                                Text(account.name(member.did)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        Spacer()
                        if member.isAdmin { Text("Admin").font(.caption.weight(.semibold)).foregroundStyle(.secondary) }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("group-member-\(member.did)")
                }
                if members.count > 30 { Text("and \(members.count - 30) more").font(.footnote).foregroundStyle(.secondary) }
            }
        }
    }

    private func installed(_ gadget: RemoteGadget) -> MiniApp? {
        library.installed.first { $0.id == gadget.installID } ?? library.mine.first { app in
            GadgetMeta.load(library.storage, app.id).published.contains { $0.uri == gadget.version.uri }
        }
    }

    private func open(_ gadget: RemoteGadget) {
        if let app = installed(gadget) {
            Task { await library.open(app) }
        } else {
            library.gadgetSheet = .gadget(gadget)
        }
    }
}

extension AtmosphereGroup {
    /// A color of its own, from its DID, for when it has no pictures.
    var color: Color {
        let hash = did.unicodeScalars.reduce(UInt64(5381)) { ($0 &* 33) ^ UInt64($1.value) }
        return Color(hue: Double(hash % 360) / 360, saturation: 0.55, brightness: 0.8)
    }

    var initials: String {
        let words = name.split(separator: " ").prefix(2)
        return words.compactMap { $0.first.map(String.init) }.joined().uppercased()
    }
}
