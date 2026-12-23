#if os(iOS)
import CoreSpotlight
import SwiftJSX
import SwiftJSXHost
import SwiftUI

/// The whole app: the gadget, edge to edge.
///
/// ```swift
/// @main struct GadgetApp: App {
///     var body: some Scene { StandaloneScene() }
/// }
/// ```
public struct StandaloneScene: Scene {
    @Environment(\.scenePhase) private var phase

    public init() {}

    public var body: some Scene {
        WindowGroup {
            StandaloneGadgetView()
                // One of its own items in Spotlight (`useSearchableItems`).
                .onContinueUserActivity(CSSearchableItemActionType) { activity in
                    guard let id = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String else { return }
                    StandaloneSystem.shared.opened(id, in: StandaloneGadget.shared)
                }
        }
        .onChange(of: phase) { _, phase in
            if phase == .background { StandaloneGadget.shared.wentToBackground() }
        }
        .backgroundTask(.appRefresh(StandaloneGadget.refreshTask)) {
            await StandaloneGadget.shared.refreshInBackground()
        }
    }
}

/// The gadget, over its launch color until it draws (or what went wrong).
public struct StandaloneGadgetView: View {
    private let gadget = StandaloneGadget.shared

    public init() {}

    public var body: some View {
        ZStack {
            if let running = gadget.running {
                ReactView(runtime: running.runtime)
                    .id(ObjectIdentifier(running))
                    .transition(.opacity)
            } else {
                splash
            }
        }
        .animation(.easeOut(duration: 0.2), value: gadget.running == nil)
        .statusBarHidden(gadget.fullScreen)
        .persistentSystemOverlays(gadget.fullScreen ? .hidden : .automatic)
        .task {
            guard gadget.running == nil else { return }
            await gadget.open()
            // Its widgets, the first time without waiting for it to be closed.
            gadget.refreshWidgets()
        }
    }

    /// The launch screen's color, so opening the app doesn't flash, with its symbol on it.
    private var splash: some View {
        ZStack {
            Color("LaunchColor").ignoresSafeArea()
            if let failure = gadget.failure {
                VStack(spacing: 14) {
                    Text("The app didn't start.").font(.headline)
                    ScrollView {
                        Text(failure).font(.caption.monospaced()).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 280)
                    Button("Try Again") { Task { await gadget.open() } }.buttonStyle(.bordered)
                }
                .padding(20)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .padding(24)
            } else {
                Image(systemName: gadget.app?.manifest.icon.symbol ?? "app")
                    .font(.system(size: 76, weight: .semibold))
                    .foregroundStyle(Color("LaunchSymbol"))
                    .accessibilityLabel("Loading")
            }
        }
    }
}
#endif
