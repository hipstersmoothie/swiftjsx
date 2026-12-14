import SwiftJSX
import SwiftJSXHost
import SwiftUI

struct LibraryView: View {
    @Bindable var library: Library

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if !library.mine.isEmpty {
                        section("My Apps", library.mine)
                    }
                    section("Examples", library.examples)
                }
                .padding()
            }
            .navigationTitle("Apps")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("New App", systemImage: "plus") { library.create() }
                }
                ToolbarItem(placement: .topBarLeading) {
                    Button("Agent Settings", systemImage: "gearshape") { library.showSettings = true }
                }
            }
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
                    .contextMenu {
                        let isMine = library.mine.contains { $0.id == app.id }
                        Button(isMine ? "Edit" : "Remix", systemImage: "wand.and.stars") { library.edit(app) }
                        if isMine {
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
