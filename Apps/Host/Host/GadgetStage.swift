import SwiftJSX
import SwiftUI
import UIKit

/// Where a running gadget is drawn: one hosting controller for as long as it runs, put
/// into whichever place shows it now (the sheet, or full screen over it). Moving it
/// between them keeps the gadget's views, and the native state in them: a playing video
/// keeps playing, a game's world keeps its bodies where they were, a camera stays on.
/// Drawing it in each place afresh would start all of that over.
@MainActor
final class GadgetStage {
    let runtime: JSXRuntime
    fileprivate let controller: UIHostingController<ReactView>

    init(runtime: JSXRuntime) {
        self.runtime = runtime
        controller = UIHostingController(rootView: ReactView(runtime: runtime))
        // The gadget lays itself out in the space it gets; it doesn't size its holder.
        controller.sizingOptions = []
    }

    /// Its sheet (or cover) is still sliding in or out: a picture now would have what's behind
    /// it in it.
    var isMoving: Bool {
        sequence(first: controller as UIViewController, next: \.parent).contains {
            $0.transitionCoordinator != nil || $0.isBeingPresented || $0.isBeingDismissed
        }
    }

    /// Puts the gadget in `holder`, taking it from wherever it was.
    fileprivate func mount(in holder: StageHolder) {
        guard controller.parent !== holder else { return }
        if controller.parent != nil {
            controller.willMove(toParent: nil)
            controller.view.removeFromSuperview()
            controller.removeFromParent()
        }
        holder.addChild(controller)
        controller.view.frame = holder.view.bounds
        controller.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        holder.view.addSubview(controller.view)
        controller.didMove(toParent: holder)
    }
}

/// A place the stage can be shown. The active one takes it as it appears (full screen as
/// it covers the sheet), or as it becomes active while on screen (the sheet again as full
/// screen goes). Only while it's in a window: a gadget taken off screen even for a moment
/// sees its views disappear (a video pauses).
final class StageHolder: UIViewController {
    let stage: GadgetStage
    var active = true {
        didSet { takeStage() }
    }

    init(stage: GadgetStage) {
        self.stage = stage
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        // Its view says when it's put in a window: view controllers in a representable
        // don't always hear that they appeared (one added to a sheet already on screen).
        let view = WindowWatchingView()
        view.backgroundColor = .clear
        view.movedToWindow = { [weak self] in self?.takeStage() }
        self.view = view
    }

    private func takeStage() {
        guard active, isViewLoaded, view.window != nil else { return }
        stage.mount(in: self)
    }
}

private final class WindowWatchingView: UIView {
    var movedToWindow: (() -> Void)?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { movedToWindow?() }
    }
}

/// The stage in SwiftUI. It spans the safe area it's given (the gadget minds the safe
/// area itself, and the keyboard), so lay it out edge to edge where the gadget should
/// draw, with `ignoresSafeArea`.
struct GadgetStageView: UIViewControllerRepresentable {
    let stage: GadgetStage
    /// Whether this is where the gadget shows now (the sheet isn't while full screen covers it).
    var active = true

    func makeUIViewController(context: Context) -> StageHolder {
        let holder = StageHolder(stage: stage)
        holder.active = active
        return holder
    }

    func updateUIViewController(_ holder: StageHolder, context: Context) {
        if holder.active != active { holder.active = active }
    }
}
