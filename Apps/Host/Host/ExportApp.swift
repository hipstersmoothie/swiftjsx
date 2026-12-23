import SwiftJSXHost
import SwiftUI
import UIKit

/// Leaving gadg.at: a gadget as an Xcode project, to run and publish as an app of its own
/// (`StandaloneExport`). Says what that takes and what stays behind, then hands over a zip.
struct ExportAppSheet: View {
    let app: MiniApp
    let storage: HostStorage
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var includesData = true
    /// The zip for the choice above, once it's written.
    @State private var zip: URL?
    @State private var failure: String?

    private static let guide = URL(string: "https://gadg.at/guides/standalone")!
    private var behind: [StandaloneExport.Note] { StandaloneExport.leavesBehind(app) }
    private var hasData: Bool { FileManager.default.fileExists(atPath: storage.dataDirectory(for: app).path) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 22) {
                    HomeScreenIconArt(icon: app.manifest.icon)
                        .frame(width: 84, height: 84)
                        .clipShape(RoundedRectangle(cornerRadius: 84 * 0.225, style: .continuous))
                        .shadow(color: .black.opacity(0.18), radius: 8, y: 4)
                        .padding(.top, 8)
                        .accessibilityHidden(true)
                    VStack(spacing: 8) {
                        Text("\(app.manifest.name), without gadg.at")
                            .font(.system(.title2, design: .rounded, weight: .bold))
                            .multilineTextAlignment(.center)
                        Text("Take it with you as an Xcode project: an app with its own icon that's yours to run, change and put on the App Store.")
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        Step(number: 1, text: "Send the project to a Mac, with AirDrop or Files.")
                        Step(number: 2, text: "Open it in **Xcode**, which is free from Apple.")
                        Step(number: 3, text: "Pick your iPhone and press **Run**.")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if hasData {
                        VStack(alignment: .leading, spacing: 6) {
                            Toggle("Include My Data", isOn: $includesData)
                                .font(.system(.body, design: .rounded, weight: .semibold))
                                .accessibilityIdentifier("includeData")
                            Text("What you've kept in it, for your own copy. Builds for the App Store leave it out, but anyone you give the project to can read it.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        .padding(16)
                        .sticker(cornerRadius: 18, lift: 3, line: 2)
                    }
                    if !behind.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Stays behind").font(.system(.headline, design: .rounded))
                            ForEach(behind, id: \.self) { note in
                                Text("\(Text(note.title).bold()): \(note.text)").font(.subheadline)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if let failure {
                        Text(failure).font(.footnote).foregroundStyle(.red)
                    }
                    export
                    Button("Read the Guide") { openURL(Self.guide) }
                        .font(.system(.subheadline, design: .rounded, weight: .semibold))
                    Text("\(app.manifest.name) stays in gadg.at too.").font(.footnote).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 12)
            }
            .background { DotGrid() }
            .fontDesign(.rounded)
            .navigationTitle("Export as an App")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.large])
        .task(id: includesData) { await write() }
    }

    @ViewBuilder private var export: some View {
        let label = PillLabel(title: "Export \(app.manifest.name)", systemImage: "square.and.arrow.up")
        if let zip {
            ShareLink(item: zip) { label }.buttonStyle(.sticker).accessibilityIdentifier("exportApp")
        } else {
            label.opacity(0.5).accessibilityHidden(true)
        }
    }

    /// Writes the zip ahead of the tap (a few hundredths of a second), so Export goes straight
    /// to the share sheet.
    private func write() async {
        zip = nil
        failure = nil
        guard let icon = HomeScreen.appIconPNG(app.manifest.icon) else { failure = "Couldn't draw its icon."; return }
        let color = Color(manifest: app.manifest.icon.color ?? "blue")
        let export = StandaloneExport(
            app: app, look: .init(iconPNG: icon, color: HomeScreen.hex(color), symbolColor: HomeScreen.hex(color.glyph)),
            engine: .init(revision: Bundle.main.object(forInfoDictionaryKey: "SwiftJSXRevision") as? String),
            data: includesData && hasData ? storage.dataDirectory(for: app) : nil)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("export")
        do {
            let start = ContinuousClock.now
            let url = try await Task.detached { try export.zip(into: folder) }.value
            guard !Task.isCancelled else { return }
            zip = url
            Automation.log("export: \(url.path) in \(ContinuousClock.now - start)")
        } catch {
            failure = "Couldn't make the project: \(error.localizedDescription)"
        }
    }
}

extension HomeScreen {
    /// The icon as the App Store takes it: 1024 px, square, no alpha channel.
    @MainActor static func appIconPNG(_ icon: MiniAppManifest.Icon) -> Data? {
        let renderer = ImageRenderer(content: HomeScreenIconArt(icon: icon).frame(width: 1024, height: 1024))
        renderer.scale = 1
        renderer.isOpaque = true
        return renderer.uiImage?.pngData()
    }
}
