import SwiftUI
#if os(iOS)
import UIKit
#endif

/// `<Portal>`: its children draw in a window above everything in the app,
/// presented sheets and the navigation and tab bars included (toasts, a
/// thumbnail flying to the cart), placed in the screen by `alignment`. Touches
/// go through to the app, unless `interactive`: then the children's own
/// frames take them. On macOS they draw in place.
struct PortalHost: View {
    let node: Node

    var body: some View {
        #if os(iOS)
        PortalAnchor(node: node)
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
        #else
        ZStack { Children(node: node) }
        #endif
    }
}

#if os(iOS)
/// Finds the window scene and keeps `node` registered with its portal window
/// while mounted.
private struct PortalAnchor: UIViewRepresentable {
    let node: Node
    @Environment(\.jsxRuntime) private var runtime

    func makeUIView(context: Context) -> AnchorView {
        let view = AnchorView()
        view.onWindow = { [node, weak runtime] scene in
            guard let scene, let runtime, !runtime.isClosed else { return }
            let portals = runtime.portals ?? PortalWindows()
            runtime.portals = portals
            portals.add(node, runtime: runtime, scene: scene)
        }
        view.remove = { [weak runtime] in runtime?.portals?.prune() }
        return view
    }

    func updateUIView(_ view: AnchorView, context: Context) {}

    static func dismantleUIView(_ view: AnchorView, coordinator: ()) {
        view.remove?()
    }

    final class AnchorView: UIView {
        var onWindow: ((UIWindowScene?) -> Void)?
        var remove: (() -> Void)?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let scene = window?.windowScene {
                onWindow?(scene)
            }
        }
    }
}

/// One passthrough window per scene, showing every mounted `<Portal>` of one
/// runtime (each guest app has its own, so their portals' events go to them).
@MainActor @Observable
final class PortalWindows {
    private(set) var nodes: [Node] = []
    /// Frames (window coordinates) of portals' children. Whether they take
    /// touches is decided when one arrives: the portal's `interactive` now,
    /// and only children still mounted.
    @ObservationIgnored var touchFrames: [Int: (portal: Node, child: Node, frame: CGRect)] = [:]

    func takesTouch(at point: CGPoint) -> Bool {
        touchFrames.values.contains { entry in
            entry.portal.bool("interactive") && entry.portal.parent != nil && entry.child.parent === entry.portal
                && entry.frame.contains(point)
        }
    }
    @ObservationIgnored private var windows: [ObjectIdentifier: PassthroughWindow] = [:]

    func add(_ node: Node, runtime: JSXRuntime, scene: UIWindowScene) {
        if !nodes.contains(where: { $0 === node }) { nodes.append(node) }
        let key = ObjectIdentifier(scene)
        if windows[key] == nil {
            let window = PassthroughWindow(windowScene: scene)
            window.portals = self
            window.windowLevel = .alert + 1
            window.backgroundColor = .clear
            let host = PortalHostingController(rootView: PortalRoot(windows: self).environment(\.jsxRuntime, runtime))
            host.view.backgroundColor = .clear
            window.rootViewController = host
            window.isHidden = false
            windows[key] = window
        }
        // Nodes leave when React removes them (their parent's children change).
        prune()
    }

    /// The runtime is closing: take its windows down.
    func close() {
        nodes = []
        touchFrames = [:]
        for window in windows.values {
            window.isHidden = true
            window.rootViewController = nil
        }
        windows = [:]
    }

    /// Drops portals React has unmounted; hides windows with nothing to show.
    func prune() {
        nodes.removeAll { $0.parent == nil }
        touchFrames = touchFrames.filter { _, entry in entry.child.parent === entry.portal && entry.portal.parent != nil }
        for window in windows.values { window.isHidden = nodes.isEmpty }
    }
}

private struct PortalRoot: View {
    let windows: PortalWindows

    var body: some View {
        ZStack {
            ForEach(windows.nodes) { node in
                let placement = alignment(node.string("alignment")) ?? .center
                let full = node.bool("fullScreen")
                ZStack(alignment: placement) {
                    ForEach(node.children.filter { !$0.isAttachment }) { child in
                        NodeView(node: child)
                            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                                windows.touchFrames[child.id] = (node, child, frame)
                            }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: placement)
                // `fullScreen`: edge to edge (a drawer, an image viewer); otherwise
                // inset from the screen's edges and safe area (a toast).
                .padding(full ? 0 : 16)
                .ignoresSafeArea(.all, edges: full ? .all : [])
                .onDisappear { windows.prune() }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea(.container, edges: [])
    }
}

/// The portal window's root. The window is above the app's, so UIKit asks it about the
/// status bar and the home indicator; the app decides those (`statusBarHidden`, a
/// full-screen cover that hides them), so it passes the question down to the app's window.
private final class PortalHostingController<Content: View>: UIHostingController<Content> {
    /// What the app's window would answer with: its root, or the last view controller
    /// presented over it that takes over the status bar (a full-screen cover).
    private var appController: UIViewController? {
        guard let scene = view.window?.windowScene else { return nil }
        let app = scene.windows.last { !($0 is PassthroughWindow) && !$0.isHidden && $0.windowLevel == .normal }
        guard var answer = app?.rootViewController else { return nil }
        var next = answer.presentedViewController
        while let presented = next {
            if presented.modalPresentationStyle == .fullScreen || presented.modalPresentationCapturesStatusBarAppearance {
                answer = presented
            }
            next = presented.presentedViewController
        }
        return answer
    }

    override var childForStatusBarHidden: UIViewController? { appController }
    override var childForStatusBarStyle: UIViewController? { appController }
    override var childForHomeIndicatorAutoHidden: UIViewController? { appController }
}

/// Asks every window again about the status bar and the home indicator. A portal window
/// sits above the app's and answers for it, so the app's own updates (SwiftUI's
/// `statusBarHidden` changing) don't reach UIKit until something asks again.
@MainActor
public func refreshSystemOverlays() {
    func ask() {
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            for window in scene.windows {
                window.rootViewController?.setNeedsStatusBarAppearanceUpdate()
                window.rootViewController?.setNeedsUpdateOfHomeIndicatorAutoHidden()
            }
        }
    }
    // After this update, when SwiftUI hands its preferences to UIKit; and again once an
    // animated change has settled (it hands them over later).
    DispatchQueue.main.async { ask() }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { ask() }
}

/// Takes touches only inside interactive portals' children; the rest go to
/// the app. (SwiftUI content has no UIViews of its own to hit-test.)
final class PassthroughWindow: UIWindow {
    weak var portals: PortalWindows?

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let inside = MainActor.assumeIsolated { portals?.takesTouch(at: point) ?? false }
        return inside ? super.hitTest(point, with: event) : nil
    }
}
#endif
