import SwiftJSX
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// The share extension ("Send to…" a gadget). It can't run a gadget (the
// gadget's storage is the app's), so it leaves what was shared in the App
// Group's inbox; the app hands it to the gadget's `shareTarget` handler the
// next time it runs. Gadgets that take shared things are listed in the App
// Group by the app (WidgetPublisher).

final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        let model = ShareModel(context: extensionContext)
        let host = UIHostingController(rootView: ShareView(model: model))
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
        Task { await model.load() }
    }
}

@MainActor @Observable
final class ShareModel {
    let context: NSExtensionContext?
    let shelf = ShareShelf(appGroup: "group.at.gadg.app")
    var text: String?
    var url: String?
    var title: String?
    var loaded = false
    var sentTo: String?
    var error: String?

    init(context: NSExtensionContext?) {
        self.context = context
    }

    /// Gadgets that take what was shared.
    var targets: [ShareShelf.Target] {
        (shelf?.targets() ?? []).filter { ($0.accepts.contains("url") && url != nil) || ($0.accepts.contains("text") && text != nil) }
    }

    func load() async {
        for item in (context?.inputItems as? [NSExtensionItem]) ?? [] {
            if title == nil, let content = item.attributedContentText?.string, !content.isEmpty { title = content }
            for provider in item.attachments ?? [] {
                if url == nil, provider.hasItemConformingToTypeIdentifier(UTType.url.identifier),
                   let value = try? await provider.loadItem(forTypeIdentifier: UTType.url.identifier) {
                    url = (value as? URL)?.absoluteString ?? (value as? String)
                } else if text == nil, provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier),
                          let value = try? await provider.loadItem(forTypeIdentifier: UTType.plainText.identifier) {
                    text = value as? String
                }
            }
        }
        // A web page shares its URL; Safari's attributed text is the page title.
        if text == nil, url == nil, let title { text = title }
        if let url, title == url { title = nil }
        loaded = true
    }

    func send(to target: ShareShelf.Target) {
        guard let shelf else { error = "This build of gadg.at has no App Group, so it can't take shared things yet."; return }
        do {
            try shelf.send(SharedItem(appID: target.appID, text: target.accepts.contains("text") ? text : nil,
                                      url: target.accepts.contains("url") ? url : nil, title: title))
            sentTo = target.appName
            Task {
                try? await Task.sleep(for: .seconds(1.2))
                self.context?.completeRequest(returningItems: nil)
            }
        } catch {
            self.error = "Couldn't send it: \(error.localizedDescription)"
        }
    }

    func cancel() {
        context?.cancelRequest(withError: CocoaError(.userCancelled))
    }
}

struct ShareView: View {
    let model: ShareModel

    var body: some View {
        NavigationStack {
            List {
                if let preview = model.title ?? model.text ?? model.url {
                    Section { Text(preview).lineLimit(3).foregroundStyle(.secondary) }
                }
                if let sentTo = model.sentTo {
                    Label("Sent to \(sentTo). It's added the next time gadg.at runs.", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                } else if let error = model.error {
                    Text(error).foregroundStyle(.red)
                } else if model.loaded && model.targets.isEmpty {
                    Text(model.shelf == nil ? "This build of gadg.at has no App Group yet." : "None of your gadgets takes this. Gadgets that do (like Todos) show up here.")
                        .foregroundStyle(.secondary)
                } else {
                    Section("Send to") {
                        ForEach(model.targets) { target in
                            Button { model.send(to: target) } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: target.symbol ?? "app").foregroundStyle(.white)
                                        .frame(width: 32, height: 32)
                                        .background(Self.color(target.color), in: RoundedRectangle(cornerRadius: 8))
                                    VStack(alignment: .leading) {
                                        Text(target.title)
                                        Text(target.appName).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .accessibilityIdentifier("share-\(target.appID)")
                        }
                    }
                }
            }
            .navigationTitle("gadg.at")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { model.cancel() } }
            }
        }
    }

    static func color(_ name: String?) -> Color {
        switch name {
        case "red": .red
        case "orange": .orange
        case "yellow": .yellow
        case "green": .green
        case "mint": .mint
        case "teal": .teal
        case "cyan": .cyan
        case "indigo": .indigo
        case "purple": .purple
        case "pink": .pink
        case "brown": .brown
        case "gray": .gray
        default: .blue
        }
    }
}
