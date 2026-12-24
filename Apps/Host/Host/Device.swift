import GameController
import SwiftUI
import UIKit

/// What the app is running on, for the few things that differ: the words ("this phone")
/// and what a Mac has no use for. Layouts go by the room there is, not by this.
@MainActor enum Device {
    /// The iPad app, on a Mac ("Designed for iPad").
    static let isMac = ProcessInfo.processInfo.isiOSAppOnMac
    static let isPhone = UIDevice.current.userInterfaceIdiom == .phone

    /// "phone", "iPad" or "Mac", for "on your …" and "this …".
    static let noun = isMac ? "Mac" : isPhone ? "phone" : "iPad"
    /// The same with its product name: "On This iPhone".
    static let name = isMac ? "Mac" : isPhone ? "iPhone" : "iPad"

    /// There's a hardware keyboard: always on a Mac, maybe on an iPad.
    static var hasKeyboard: Bool { isMac || GCKeyboard.coalesced != nil }

    /// A window can't be made too small to use.
    static func limitWindows() {
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            scene.sizeRestrictions?.minimumSize = CGSize(width: 390, height: 620)
        }
    }
}

/// The menu bar on a Mac and iPad, and the shortcuts a hardware keyboard shows when ⌘ is held.
struct HostCommands: Commands {
    let library: Library

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Gadget", systemImage: "plus") { library.closeThen { library.create() } }
                .keyboardShortcut("n")
                .disabled(library.editor != nil || library.hasSheetUp)
            // In the same group: one after a replaced group doesn't show.
            Button("Save Gadget", systemImage: "square.and.arrow.down") { library.editor?.save() }
                .keyboardShortcut("s")
                .disabled(library.editor?.canSave != true)
        }
        CommandGroup(replacing: .appSettings) {
            Button("Settings…", systemImage: "gear") { library.closeThen { library.showAccount = true } }
                .keyboardShortcut(",")
                .disabled(library.editor != nil || library.hasSheetUp)
        }
        CommandMenu("Gadget") {
            Button(library.fullScreen ? "Exit Full Screen" : "Full Screen", systemImage: "arrow.up.left.and.arrow.down.right") {
                library.setFullScreen(!library.fullScreen)
            }
            .keyboardShortcut("f", modifiers: [.command, .shift])
            .disabled(library.running == nil)
            Button("Restart", systemImage: "arrow.clockwise") {
                if let editor = library.editor {
                    Task { await editor.session.restart() }
                } else if let app = library.running?.app {
                    Task { await library.open(app) }
                }
            }
            .keyboardShortcut("r")
            .disabled(library.running == nil && library.editor == nil)
            Divider()
            Button("Stop Building", systemImage: "stop.circle") { library.editor?.agent?.cancel() }
                .keyboardShortcut(".")
                .disabled(library.editor?.agent?.isRunning != true)
        }
    }
}

extension View {
    /// Bars of our own at the top of a window: clear of its close and resize buttons
    /// (iPadOS 26's windows have them in the corner).
    @ViewBuilder func clearOfWindowControls() -> some View {
        if #available(iOS 26, *) { containerCornerOffset(.leading, sizeToFit: true) } else { self }
    }
}
